# Juken 5++ Pro untuk iPhone (SwiftUI Native v2.0)

Aplikasi **SwiftUI Native** murni iOS (IPA untuk sideload) dengan menu lengkap bergaya **APK Juken 5+** serta dukungan ganda **Bluetooth BLE (`Juken5-iOS`)** dan **Wi-Fi (`Juken5-Logger`)**.

## Fitur Utama
- **Koneksi Ganda + Simulator:**
  - **Bluetooth BLE (Nordic UART Service):** konek ke ESP32 `Juken5-iOS` tanpa mematikan paket data seluler iPhone.
  - **Wi-Fi WebSocket:** konek ke `ws://192.168.4.1/ws` pada jaringan `Juken5-Logger`.
  - **Simulator ECU:** dilengkapi rig bukaan gas & dyno pull dengan preset map **Vario 125 KZR Bore-Up 59mm**.
- **GET MAP (100% Read-Only Aman):**
  - Membaca penuh blok `#B1#` (1.022 byte: Limiter, TPS Min/Max, Fuel/Ign Start, Warm-Up, Idle/Decel/Jet Fuel, Dwell, Fan & Overheat) dan `#B2#` (10.258 byte: 5 tabel 21×61) beserta verifikasi CRC32 STM32.
- **Semua Menu Utama Juken 5+:**
  - **Live Meter** (Tachometer radial, spektrum AFR, TPS, 6 kartu sensor, perekam cepat)
  - **Mapping Live** (Tabel 2D real-time dengan crosshair sel aktif berjalan mengikuti RPM & TPS motor)
  - **Base Map, Fuel Correction, Effective Bensin & Duty %, Ignition Timing, Injector Timing** (Tabel Heatmap Canvas 120fps, kurva 2D, mode pembanding selisih `FILE - ECU`, & edit blok di mode `FILE DATA`)
  - **Fuel & Ignition Start, Warm Up (dengan deteksi peringatan +23°), Idle / Decel / Jet Fuel, ECU Limiter & Fan/Overheat, Dwell & Kalibrasi TPS**
  - **Data Logger, Sinkronisasi Blackbox Mode Saku ESP32, & AFR History Heatmap**
  - **File Data Manager & Ekspor CSV Excel**

## Cara Build & Pasang IPA
1. Push commit ke branch `main` (misal lewat **GitHub Desktop**).
2. Buka tab **Actions** di GitHub → pilih run **Build IPA** terbaru yang hijau → unduh **Juken5-ipa** di bagian *Artifacts*.
3. Ekstrak `Juken5.ipa`, lalu sideload ke iPhone memakai **Sideloadly** atau **AltStore**.
