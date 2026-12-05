# Juken 5+ untuk iPhone

Aplikasi iPhone (IPA untuk sideload) yang menampilkan dashboard Juken 5+ dan terhubung ke
ESP32 **Juken5Mode** lewat Wi-Fi (`ws://192.168.4.1/ws`).

| Bagian | Isi |
|---|---|
| `Juken5/` | Cangkang Swift: WKWebView layar penuh, layar tetap menyala, unduhan CSV ke lembar Bagikan |
| `Web/` | Web app (JavaScript/CSS) yang dibundel di dalam aplikasi |
| `project.yml` | Definisi proyek Xcode (dibuat otomatis oleh XcodeGen) |
| `.github/workflows/build-ipa.yml` | Build IPA di GitHub Actions (macOS) |

## Mengunduh IPA

1. Buka repo ini di GitHub → tab **Actions** → run **Build IPA** terbaru yang berstatus hijau.
2. Di bagian **Artifacts**, unduh **Juken5-ipa** (berupa ZIP berisi `Juken5.ipa`).
3. Ekstrak ZIP tersebut.

## Sideload ke iPhone

**Sideloadly (Windows):**
1. Pasang [Sideloadly](https://sideloadly.io) dan iTunes versi dari situs Apple (bukan Microsoft Store).
2. Colok iPhone, buka Sideloadly, seret `Juken5.ipa`, isi Apple ID, klik **Start**.
3. Di iPhone: **Pengaturan → Umum → VPN & Manajemen Perangkat** → percayai Apple ID kamu.
4. iOS 16 ke atas: aktifkan **Pengaturan → Privasi & Keamanan → Mode Pengembang**.

Dengan Apple ID gratis, aplikasi harus dipasang ulang setiap **7 hari** (AltStore/SideStore bisa
memperbaruinya otomatis).

## Pemakaian

1. Nyalakan ESP32 (mode Logger), sambungkan iPhone ke Wi-Fi **Juken5-Logger**.
2. Buka aplikasi **Juken 5+**. Saat pertama kali, izinkan akses **Jaringan Lokal**.
   Kalau tidak sengaja ditolak: **Pengaturan → Juken 5+ → Jaringan Lokal** → aktifkan.

## Memperbarui web app

Dari folder proyek induk:

```powershell
python work\optimize_web.py          # bangun ulang web app
powershell -File juken5-ios\tools\sync-web.ps1   # salin ke Web/ + render ikon
```

Lalu commit dan push; GitHub Actions membuat IPA baru otomatis.
