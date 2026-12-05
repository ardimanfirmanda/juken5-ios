# Salin web app hasil optimasi (work/web-opt) ke proyek iOS dan render ikon aplikasi.
# Jalankan dari folder juken5-ios:  powershell -File tools/sync-web.ps1
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$src = Join-Path (Split-Path -Parent $repo) 'work\web-opt'
$dst = Join-Path $repo 'Web'
if (!(Test-Path "$src\index.html")) { throw "Web app belum dibangun: jalankan python work\optimize_web.py" }
if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
Copy-Item $src $dst -Recurse
Write-Output "Web app disalin ke $dst"

# Ikon 1024x1024 penuh (iOS membulatkan sudutnya sendiri), dirender dengan Chrome headless.
$svg = (Get-Content "$dst\icon.svg" -Raw).Replace('rx="56"', 'rx="0"')
$tmp = Join-Path $env:TEMP 'juken5-icon'
New-Item -ItemType Directory -Force $tmp | Out-Null
$html = "<!doctype html><html><body style='margin:0;background:#0b0e13'>" +
        $svg.Replace('<svg ', '<svg width="1024" height="1024" ') + "</body></html>"
Set-Content "$tmp\icon.html" $html -Encoding utf8
$chrome = Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'
$png = Join-Path $repo 'Juken5\Assets.xcassets\AppIcon.appiconset\icon-1024.png'
$ErrorActionPreference = 'Continue'  # Chrome menulis log ke stderr; jangan dianggap gagal.
$chromeArgs = @('--headless=new', '--disable-gpu', '--hide-scrollbars', '--force-device-scale-factor=1',
          "--user-data-dir=$tmp\profile", '--window-size=1024,1024', "--screenshot=$png",
          "file:///$($tmp.Replace('\','/'))/icon.html")
Start-Process -FilePath $chrome -ArgumentList $chromeArgs -Wait -WindowStyle Hidden
$ErrorActionPreference = 'Stop'
if (!(Test-Path $png)) { throw "Gagal membuat ikon" }
Write-Output "Ikon: $png"

