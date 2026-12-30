# Alt Juken+ untuk iPhone (SwiftUI Native v3.4.4)

Aplikasi **SwiftUI Native** murni iOS (tanpa mode simulasi palsu) untuk membaca dan mengelola data ECU BRT Juken 5 / 5+ secara real-time melalui modul ESP32-S3 (`esp32s3_juken5_gc9a01_sd_v4` / `v5`).

## 3 Mode Koneksi Murni (Tanpa Simulasi)
- **Wi-Fi Only:** Koneksi kecepatan tinggi langsung ke SoftAP ESP32 (`Juken5-Logger`, `ws://192.168.4.1/ws`) melalui `Network.framework` (`NWConnection`) yang mengikat antarmuka Wi-Fi iPhone meskipun Data Seluler 4G/5G tetap menyala.
- **BT Only:** Koneksi hemat daya melalui Bluetooth Low Energy NUS (`Juken5-iOS`) tanpa perlu mengganti koneksi Wi-Fi iPhone.
- **Keduanya:** Mengaktifkan Wi-Fi dan Bluetooth BLE secara bersamaan dengan prioritas kecepatan Wi-Fi serta failover otomatis ke Bluetooth BLE.

## Fitur Utama
- **Shortcut Race Cockpit:** Backfire (Pop & Bang), Timing Kuda (Rumble Idle), dan Golden Backup 1-klik restore bit-per-bit dengan verifikasi Core aktif serta STM32 CRC-32.
- **Auto Tune AFR (v3.4.0, porting Juken PC v0.5):** Merekam AFR wideband per sel `21×61` di latar belakang saat mesin panas, gas & RPM stabil minimal 1 detik, bukan engine brake, dan AFR valid `9.5–19.5`. Menghitung saran Fuel Correction (`±5%` default) serta perkiraan sel kosong sekitar (`~`, pengurangan bensin dibatasi `2%`). Penerapan hanya mengubah `FILE DATA` dan bisa diurungkan, lalu dikirim ke ECU lewat modal konfirmasi keamanan (cek Core aktif, cek RPM, persetujuan mesin hidup, PIN v5, dan bedah byte Fuel Correction `#B2#`). Mendukung ekspor CSV.
- **Kontrol Emoticon GIF GC9A01 (v3.4.0):** Mengatur 4 mode tampilan layar bulat (`GIF + HUD`, `GIF Penuh`, `MoTeC + Popup`, `MoTeC Saja`), 6 pilihan tint warna RGB, 8 tombol reaksi cepat, pemetaan bebas 10 kondisi motor dari katalog lengkap 71 GIF `128×64`, ekspor JSON ke clipboard, serta sinkronisasi protokol `@ESP:GIF_*` ke ESP32-S3.
- **GET MAP & Pro Tuning:** Membaca penuh blok `#B1#` (1.022 byte) dan `#B2#` (10.258 byte: 5 tabel 21×61) beserta verifikasi CRC-32 STM32, Live Meter, Mapping Live dengan jejak merah gradasi, Data Logger MicroSD, Diagnostik 8 sensor, dan ketik angka manual (Tap-to-Type).

## PIN Tulis ECU (Firmware ESP32-S3 v5)
Firmware `esp32s3_juken5_gc9a01_sd_v5` hanya menerima tulis ECU (`W_BEGIN/W_CHUNK/W_COMMIT`) dari koneksi yang terotorisasi:
- **Bluetooth BLE:** saat pertama kali tersambung, iOS menampilkan dialog pairing. Masukkan **PIN 6 digit** yang tampil di layar bulat ESP32 saat boot. Setelah pairing, tulis ECU langsung diizinkan.
- **Wi-Fi:** aplikasi otomatis mengirim `@ESP:AUTH;<PIN>` sebelum tulis ECU. Kalau PIN belum tersimpan, aplikasi menampilkan dialog PIN. PIN yang benar disimpan di **Keychain** iPhone. PIN juga bisa disimpan atau dihapus di *Mode Koneksi ESP32 → PIN TULIS ECU*.
- **Sandi Wi-Fi** `Juken5-Logger` di firmware v5 unik per unit dan tampil di layar ESP32 saat boot.
- **Firmware v4** tidak membalas `@ESP:AUTH_STATE`. Aplikasi mendeteksinya otomatis dan menulis tanpa PIN seperti sebelumnya.
- Kalau PIN ESP32 diganti (`!pin new` lalu `!blebonds clear`), hapus *Juken5-iOS* di *Settings → Bluetooth* iPhone lalu pairing ulang.

## Cara Build & Pasang IPA
1. Push commit ke branch `main` (lewat **GitHub Desktop** atau `git push origin main`).
2. GitHub Actions otomatis mem-build `AltJukenPlus-v<versi>-b<build>.ipa`, menerbitkan **GitHub Release**, dan memperbarui katalog `source.json`.

## Update Langsung dari iPhone (Mango / ESign / KSign / Feather / SideStore / AltStore)
Tambahkan URL repositori Source berikut 1 kali saja di aplikasi signer Anda (Mango / ESign / KSign / Feather / SideStore / AltStore):

```text
https://raw.githubusercontent.com/ardimanfirmanda/juken5-ios/main/source.json
```

Setelah ditambahkan, setiap kali ada rilis baru di GitHub Actions, Anda cukup refresh source di Mango / ESign / KSign lalu tekan **Download / Update** dan tanda tangani langsung dari iPhone tanpa perlu buka GitHub atau memakai Sideloadly di laptop.

## Aplikasi Lain di Source Ini: Locus
[Locus](https://github.com/ChrisMack32/Locus) (simulasi lokasi GPS, iOS 18+, lisensi MIT, buatan ChrisMack32) ikut tersedia di URL Source yang sama. IPA di-build oleh `.github/workflows/build-locus.yml` dari commit di `locus/upstream-commit.txt`. Untuk memperbarui Locus, ganti isi file itu dengan hash commit baru lalu push ke `main`. Panduan pairing dan LocalDevVPN ada di [SETUP.md Locus](https://github.com/ChrisMack32/Locus/blob/main/SETUP.md).
