"""Tambahkan atau perbarui entri Locus di source.json (entri aplikasi lain tidak disentuh)."""
import json
import os

BUNDLE_ID = "com.chrismack.locus"

repo = os.environ["REPO"]
tag = os.environ["TAG"]
version = os.environ["VERSION"]
build = os.environ["BUILD"]
ipa = os.environ["IPA_FILE"]
date = os.environ["DATE_ISO"]
notes = f"Locus v{version} (build {build}) dari sumber resmi ChrisMack32/Locus"
url = f"https://github.com/{repo}/releases/download/{tag}/{os.path.basename(ipa)}"
size = os.path.getsize(ipa)

with open("source.json", encoding="utf-8") as f:
    data = json.load(f)

app = next((a for a in data["apps"] if a["bundleIdentifier"] == BUNDLE_ID), None)
if app is None:
    app = {"name": "Locus", "bundleIdentifier": BUNDLE_ID}
    # Harus di akhir: build-ipa.yml memperbarui Alt Juken+ lewat apps[0].
    data["apps"].append(app)

app.update({
    "developerName": "ChrisMack32",
    "subtitle": "Simulasi lokasi GPS iPhone",
    "localizedDescription": (
        "Aplikasi open source (MIT) untuk simulasi lokasi GPS lewat layanan developer Apple: "
        "teleport di peta, joystick, rute, dan GPX. Butuh iOS 18+, LocalDevVPN, dan pairing "
        "(langsung di iPhone pada iOS 27, atau file RPPairing pada iOS 18-26). "
        "Sumber: https://github.com/ChrisMack32/Locus"
    ),
    "iconURL": f"https://raw.githubusercontent.com/{repo}/main/locus/icon.png",
    "category": "utilities",
    "beta": False,
    "version": version,
    "versionDate": date,
    "versionDescription": notes,
    "downloadURL": url,
    "size": size,
})
entry = {
    "version": version,
    "buildVersion": build,
    "date": date,
    "localizedDescription": notes,
    "downloadURL": url,
    "size": size,
    "minOSVersion": "18.0",
}
previous = [
    v for v in app.get("versions", [])
    if (v["version"], str(v["buildVersion"])) != (version, build)
]
app["versions"] = ([entry] + previous)[:15]
app["appPermissions"] = {
    "entitlements": [],
    "privacy": {
        "NSLocationWhenInUseUsageDescription": "Locus uses your real location so you can aim the map and return home after teleporting.",
        "NSLocationAlwaysAndWhenInUseUsageDescription": "Locus keeps a light location session alive so simulated GPS can stay active in the background.",
        "NSLocalNetworkUsageDescription": "Locus uses the local network to advertise as a pairable host (iOS 27 pairing) and to reach the developer tunnel (LocalDevVPN) for GPS override.",
    },
}

with open("source.json", "w", encoding="utf-8", newline="\n") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
    f.write("\n")
