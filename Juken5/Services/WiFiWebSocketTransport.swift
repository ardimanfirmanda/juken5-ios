import Foundation
import Network

/// Transport WebSocket RFC-6455 langsung di atas Network.framework (NWConnection)
/// yang mengikat antarmuka Wi-Fi iPhone (en0) secara eksplisit agar koneksi ke SoftAP
/// ESP32 (192.168.4.1 tanpa internet) tetap lancar walaupun Data Seluler 4G/5G aktif.
final class WiFiWebSocketTransport {
    var onStageChange: ((String) -> Void)?
    var onConnected: ((String) -> Void)?
    var onDisconnected: ((String) -> Void)?
    var onReceiveData: ((Data) -> Void)?
    var onReceiveText: ((String) -> Void)?

    private let queue = DispatchQueue(label: "id.juken5logger.wifiws")
    private var connection: NWConnection?
    private var handshakeTimeoutWork: DispatchWorkItem?
    private var pingTimer: DispatchSourceTimer?

    private var rxBuffer = Data()
    private var fragBuffer = Data()
    private var fragOpcode: UInt8 = 0
    private var upgraded = false
    private var activeAttemptId: Int = 0
    /// ESP32 yang mati mendadak tidak menutup TCP. Tanpa data masuk selama ini, koneksi dianggap putus.
    private static let rxSilenceLimitSec: TimeInterval = 30
    private var lastRxUptime: TimeInterval = 0

    private(set) var isConnected: Bool = false

    struct ParsedEndpoint {
        let host: String
        let port: UInt16
        let path: String
    }

    static func parseEndpoint(_ rawUrl: String) -> ParsedEndpoint? {
        var cleaned = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { cleaned = "ws://192.168.4.1/ws" }
        if !cleaned.contains("://") {
            cleaned = "ws://" + cleaned
        }
        guard let comps = URLComponents(string: cleaned),
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        let portVal = comps.port ?? 80
        guard portVal > 0 && portVal <= 65535 else { return nil }
        let pathVal = comps.path.isEmpty ? "/ws" : comps.path
        return ParsedEndpoint(host: host, port: UInt16(portVal), path: pathVal)
    }

    func connect(urlString: String) {
        guard let ep = Self.parseEndpoint(urlString) else {
            DispatchQueue.main.async { [weak self] in
                self?.onDisconnected?("Format alamat Wi-Fi tidak valid")
            }
            return
        }
        queue.async { [weak self] in
            self?.startConnection(endpoint: ep, forceWiFiInterface: true)
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            guard let self else { return }
            self.activeAttemptId += 1
            self.cleanupCurrentSocket()
        }
    }

    func send(_ data: Data, opcode: UInt8 = 0x02) {
        guard !data.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, self.upgraded, let conn = self.connection else { return }
            let frame = Self.encodeClientFrame(payload: data, opcode: opcode)
            conn.send(content: frame, completion: .contentProcessed { _ in })
        }
    }

    // MARK: - Internal NWConnection Lifecycle

    private func startConnection(endpoint: ParsedEndpoint, forceWiFiInterface: Bool) {
        cleanupCurrentSocket()
        activeAttemptId += 1
        let attemptId = activeAttemptId

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10

        let params = NWParameters(tls: nil, tcp: tcp)
        params.prohibitedInterfaceTypes = [.cellular]
        params.includePeerToPeer = false
        if forceWiFiInterface {
            params.requiredInterfaceType = .wifi
        }

        guard let nwPort = NWEndpoint.Port(rawValue: endpoint.port) else {
            notifyDisconnect("Port tidak valid")
            return
        }

        let conn = NWConnection(host: NWEndpoint.Host(endpoint.host), port: nwPort, using: params)
        self.connection = conn

        notifyStage(forceWiFiInterface
            ? "Menghubungi Wi-Fi \(endpoint.host):\(endpoint.port)..."
            : "Mencoba jalur lokal \(endpoint.host):\(endpoint.port)...")

        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.activeAttemptId == attemptId, !self.upgraded else { return }
            if forceWiFiInterface {
                // Fallback jika antarmuka bukan Wi-Fi standar (misal hotspot/adaptor lain)
                self.startConnection(endpoint: endpoint, forceWiFiInterface: false)
            } else {
                self.cleanupCurrentSocket()
                self.notifyDisconnect("Timeout Wi-Fi ESP32 — pastikan iPhone terhubung ke Wi-Fi Juken5-Logger")
            }
        }
        handshakeTimeoutWork = timeout
        queue.asyncAfter(deadline: .now() + (forceWiFiInterface ? 3.2 : 4.5), execute: timeout)

        conn.stateUpdateHandler = { [weak self] state in
            guard let self, self.activeAttemptId == attemptId else { return }
            switch state {
            case .ready:
                self.notifyStage("TCP tersambung · Upgrade WebSocket...")
                self.sendHttpUpgrade(conn: conn, endpoint: endpoint)
                self.receiveLoop(conn: conn, attemptId: attemptId)
            case .waiting(let err):
                if forceWiFiInterface {
                    self.startConnection(endpoint: endpoint, forceWiFiInterface: false)
                } else {
                    self.cleanupCurrentSocket()
                    self.notifyDisconnect("Menunggu Wi-Fi ESP32 (\(err.localizedDescription))")
                }
            case .failed(let err):
                if forceWiFiInterface && !self.upgraded {
                    self.startConnection(endpoint: endpoint, forceWiFiInterface: false)
                } else {
                    self.cleanupCurrentSocket()
                    self.notifyDisconnect("Koneksi Wi-Fi gagal: \(err.localizedDescription)")
                }
            case .cancelled:
                break
            default:
                break
            }
        }

        conn.start(queue: queue)
    }

    private func cleanupCurrentSocket() {
        handshakeTimeoutWork?.cancel()
        handshakeTimeoutWork = nil
        pingTimer?.cancel()
        pingTimer = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        rxBuffer.removeAll(keepingCapacity: false)
        fragBuffer.removeAll(keepingCapacity: false)
        fragOpcode = 0
        upgraded = false
        isConnected = false
    }

    private func sendHttpUpgrade(conn: NWConnection, endpoint: ParsedEndpoint) {
        var nonce = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 { nonce[i] = UInt8.random(in: 0...255) }
        let wsKey = Data(nonce).base64EncodedString()

        let hostHeader = endpoint.port == 80 ? endpoint.host : "\(endpoint.host):\(endpoint.port)"
        let req =
            "GET \(endpoint.path) HTTP/1.1\r\n" +
            "Host: \(hostHeader)\r\n" +
            "Upgrade: websocket\r\n" +
            "Connection: Upgrade\r\n" +
            "Sec-WebSocket-Key: \(wsKey)\r\n" +
            "Sec-WebSocket-Version: 13\r\n\r\n"

        if let data = req.data(using: .utf8) {
            conn.send(content: data, completion: .contentProcessed { _ in })
        }
    }

    private func receiveLoop(conn: NWConnection, attemptId: Int) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self, self.activeAttemptId == attemptId else { return }

            if let data, !data.isEmpty {
                self.handleIncomingTcpBytes(data, attemptId: attemptId)
            }

            if let error {
                self.cleanupCurrentSocket()
                self.notifyDisconnect("Wi-Fi terputus: \(error.localizedDescription)")
                return
            }

            if isComplete {
                self.cleanupCurrentSocket()
                self.notifyDisconnect("Sesi Wi-Fi ditutup oleh ESP32")
                return
            }

            if self.connection != nil {
                self.receiveLoop(conn: conn, attemptId: attemptId)
            }
        }
    }

    private func handleIncomingTcpBytes(_ chunk: Data, attemptId: Int) {
        lastRxUptime = ProcessInfo.processInfo.systemUptime
        rxBuffer.append(chunk)
        if rxBuffer.count > 2_097_152 {
            cleanupCurrentSocket()
            notifyDisconnect("Buffer Wi-Fi melebihi batas aman")
            return
        }

        if !upgraded {
            let delimiter = Data([13, 10, 13, 10]) // \r\n\r\n
            guard let range = rxBuffer.range(of: delimiter) else {
                if rxBuffer.count > 8192 {
                    cleanupCurrentSocket()
                    notifyDisconnect("Header HTTP ESP32 tidak valid")
                }
                return
            }
            let headerData = Data(rxBuffer[rxBuffer.startIndex..<range.lowerBound])
            rxBuffer = Data(rxBuffer[range.upperBound..<rxBuffer.endIndex])

            let headerStr = String(data: headerData, encoding: .utf8) ?? ""
            let firstLine = headerStr.components(separatedBy: "\r\n").first ?? ""
            guard firstLine.contains(" 101 ") else {
                cleanupCurrentSocket()
                notifyDisconnect("Upgrade WebSocket ditolak (\(firstLine))")
                return
            }

            handshakeTimeoutWork?.cancel()
            handshakeTimeoutWork = nil
            upgraded = true
            isConnected = true
            startPingTimer(attemptId: attemptId)

            DispatchQueue.main.async { [weak self] in
                self?.onConnected?("ESP32 Wi-Fi (192.168.4.1)")
            }
        }

        parseWebSocketFrames()
    }

    private func parseWebSocketFrames() {
        while rxBuffer.count >= 2 {
            let base = rxBuffer.startIndex
            let b0 = rxBuffer[base]
            let b1 = rxBuffer[base + 1]

            let fin = (b0 & 0x80) != 0
            let opcode = b0 & 0x0F
            let masked = (b1 & 0x80) != 0
            let len7 = Int(b1 & 0x7F)

            var offset = 2
            var payloadLen = 0

            if len7 < 126 {
                payloadLen = len7
            } else if len7 == 126 {
                guard rxBuffer.count >= 4 else { return }
                payloadLen = (Int(rxBuffer[base + 2]) << 8) | Int(rxBuffer[base + 3])
                offset = 4
            } else {
                guard rxBuffer.count >= 10 else { return }
                var len64: UInt64 = 0
                for i in 0..<8 {
                    len64 = (len64 << 8) | UInt64(rxBuffer[base + 2 + i])
                }
                guard len64 <= 1_048_576 else {
                    cleanupCurrentSocket()
                    notifyDisconnect("Frame WebSocket terlalu besar")
                    return
                }
                payloadLen = Int(len64)
                offset = 10
            }

            var maskKey: [UInt8] = [0, 0, 0, 0]
            if masked {
                guard rxBuffer.count >= offset + 4 else { return }
                for i in 0..<4 { maskKey[i] = rxBuffer[base + offset + i] }
                offset += 4
            }

            let totalFrameSize = offset + payloadLen
            guard rxBuffer.count >= totalFrameSize else { return }

            var payload = Data(rxBuffer[(base + offset)..<(base + totalFrameSize)])
            rxBuffer.removeFirst(totalFrameSize)
            if rxBuffer.isEmpty {
                rxBuffer.removeAll(keepingCapacity: true)
            } else if rxBuffer.startIndex > 32768 {
                rxBuffer = Data(rxBuffer)
            }

            if masked && !payload.isEmpty {
                payload = Data(payload.enumerated().map { idx, byte in byte ^ maskKey[idx & 3] })
            }

            switch opcode {
            case 0x00: // Continuation
                fragBuffer.append(payload)
                if fin {
                    deliverMessage(opcode: fragOpcode, data: fragBuffer)
                    fragBuffer.removeAll(keepingCapacity: true)
                    fragOpcode = 0
                }
            case 0x01, 0x02: // Text / Binary
                if fin {
                    deliverMessage(opcode: opcode, data: payload)
                } else {
                    fragOpcode = opcode
                    fragBuffer = payload
                }
            case 0x08: // Close
                cleanupCurrentSocket()
                notifyDisconnect("Koneksi WebSocket ditutup")
                return
            case 0x09: // Ping -> balas Pong
                if let conn = connection {
                    let pong = Self.encodeClientFrame(payload: payload, opcode: 0x0A)
                    conn.send(content: pong, completion: .contentProcessed { _ in })
                }
            case 0x0A: // Pong
                break
            default:
                break
            }
        }
    }

    private func deliverMessage(opcode: UInt8, data: Data) {
        if opcode == 0x01, let text = String(data: data, encoding: .utf8) {
            DispatchQueue.main.async { [weak self] in
                self?.onReceiveText?(text)
            }
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onReceiveData?(data)
            }
        }
    }

    private func startPingTimer(attemptId: Int) {
        pingTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 8.0, repeating: 8.0)
        timer.setEventHandler { [weak self] in
            guard let self, self.activeAttemptId == attemptId, self.upgraded, let conn = self.connection else { return }
            if ProcessInfo.processInfo.systemUptime - self.lastRxUptime > Self.rxSilenceLimitSec {
                self.cleanupCurrentSocket()
                self.notifyDisconnect("ESP32 tidak merespons lewat Wi-Fi")
                return
            }
            let ping = Self.encodeClientFrame(payload: Data(), opcode: 0x09)
            conn.send(content: ping, completion: .contentProcessed { _ in })
        }
        pingTimer = timer
        timer.resume()
    }

    private static func encodeClientFrame(payload: Data, opcode: UInt8) -> Data {
        let len = payload.count
        var frame = Data()
        frame.reserveCapacity(len + 10)
        frame.append(0x80 | (opcode & 0x0F))

        if len < 126 {
            frame.append(0x80 | UInt8(len))
        } else if len <= 65535 {
            frame.append(0x80 | 126)
            frame.append(UInt8((len >> 8) & 0xFF))
            frame.append(UInt8(len & 0xFF))
        } else {
            frame.append(0x80 | 127)
            let len64 = UInt64(len)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((len64 >> shift) & 0xFF))
            }
        }

        let mask: [UInt8] = [
            UInt8.random(in: 0...255),
            UInt8.random(in: 0...255),
            UInt8.random(in: 0...255),
            UInt8.random(in: 0...255)
        ]
        frame.append(contentsOf: mask)

        if !payload.isEmpty {
            var idx = 0
            for b in payload {
                frame.append(b ^ mask[idx & 3])
                idx += 1
            }
        }
        return frame
    }

    private func notifyStage(_ msg: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStageChange?(msg)
        }
    }

    private func notifyDisconnect(_ reason: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onDisconnected?(reason)
        }
    }
}
