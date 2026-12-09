# Juken 5++ Pro untuk iPhone (SwiftUI Native v3.2)

Aplikasi **SwiftUI Native** murni iOS (tanpa mode simulasi palsu) untuk membaca data ECU BRT Juken 5 / 5+ secara real-time melalui modul ESP32 v3 (`esp32_juken5_st7789_sd_v3`).

## 3 Mode Koneksi Murni (Tanpa Simulasi)
- **Wi-Fi Only:** Koneksi kecepatan tinggi langsung ke SoftAP ESP32 (`Juken5-Logger`, `ws://192.168.4.1/ws`) melalui `Network.framework` (`NWConnection`) yang mengikat antarmuka Wi-Fi iPhone meskipun Data Seluler 4G/5G tetap menyala.
- **BT Only:** Koneksi hemat daya melalui Bluetooth Low Energy NUS (`Juken5-iOS`) tanpa perlu mengganti koneksi Wi-Fi iPhone.
- **Keduanya:** Mengaktifkan Wi-Fi dan Bluetooth BLE secara bersamaan dengan prioritas kecepatan Wi-Fi serta failover otomatis ke Bluetooth BLE.

## Fitur Utama
- **GET MAP (100% Read-Only Aman):** Membaca penuh blok `#B1#` (1.022 byte) dan `#B2#` (10.258 byte: 5 tabel 21×61) beserta verifikasi CRC32 STM32.
- **Live Meter & Mapping Live:** Tachometer radial, spektrum AFR, TPS, 6 kartu sensor, crosshair sel tabel 2D yang mengikuti putaran mesin asli, serta **jejak histori gradasi merah berkontras tinggi** lintas seluruh tabel 2D dan kurva 1D lengkap dengan tombol toggle `JEJAK`, `RESET`, hitungan kunjungan, dan rata-rata AFR per sel.
- **Data Logger & MicroSD ESP32:** Rekam langsung di iPhone atau unduh rekaman CSV dari kartu MicroSD ESP32 lengkap dengan grafik dan AFR History Heatmap.
- **Tap-to-Type Ketik Manual & Mesin Performa Tinggi:** Seluruh angka di tabel 2D, kurva 1D (`Fuel Start`, `Warm Up`, `Dwell`), kalibrasi ADC TPS, dan seluruh parameter mesin (`Limiter`, `Idle`, `Decel`, `Jet Fuel`, `Fan`, `Overheat`, `VVA`) kini bisa langsung diketuk untuk mengetik nilai manual selain tombol `+` / `-`, disertai optimasi batch telemetri 15 Hz, tabel CRC32 cepat, dan ekspor CSV lazy bebas lag.

## Cara Build & Pasang IPA
1. Push commit ke branch `main` (lewat **GitHub Desktop** atau `git push origin main`).
2. Buka tab **Actions** di GitHub → pilih run **Build IPA** terbaru yang hijau → unduh **Juken5-ipa** di bagian *Artifacts*.
3. Ekstrak `Juken5.ipa`, lalu sideload ke iPhone memakai **Sideloadly** atau **AltStore**.
