# ZVMonitor+ (Native App iOS 12 untuk iPad Mini 2)

Aplikasi native Objective-C (`.ipa`, arsitektur `arm64`, target minimum **iOS 12.0**) untuk **iPad Mini 2**.
Karena berjalan langsung di iOS, iPad Mini 2 bisa konek langsung ke **Wi-Fi Sony ZV-E10** tanpa perlu PC/laptop saat syuting, sekaligus tetap punya **Cinema Simulator** dan dukungan **Custom MJPEG URL**.

---

## Cara Build File `.ipa` Gratis Tanpa Mac (Pakai GitHub Actions)

1. Buat repository baru di **GitHub** (boleh *Private* atau *Public*).
2. Upload seluruh isi folder `6. zve10-monitor` (atau cukup folder `ios12-app`) ke repository tersebut langsung lewat web GitHub (**Add file → Upload files**).
   - *Pastikan folder `.github/workflows/build-ios12-ipa.yml` ikut ter-upload.*
3. Buka tab **Actions** di GitHub → pilih workflow **Build ZVMonitorPlus iOS 12 IPA** → klik **Run workflow** (atau otomatis jalan saat upload/push).
4. Tunggu ~1–2 menit sampai centang hijau, lalu scroll ke bawah ke bagian **Artifacts** dan download **`ZVMonitorPlus-iOS12-IPA.zip`**.
5. Ekstrak zip-nya, di dalamnya ada 2 file:
   - **`ZVMonitorPlus-iOS12-Jailbreak.ipa`** → untuk iPad Mini 2 yang sudah **jailbreak** (permanen, tidak expired 7 hari).
   - **`ZVMonitorPlus-iOS12-Unsigned.ipa`** → untuk **Sideloadly** di Windows kalau iPad belum jailbreak.

---

## Cara Install di iPad Mini 2

### Opsi A — iPad Jailbreak (Permanen)
1. Di Sileo / Cydia / Zebra, install tweak **`AppSync Unified`** (dari repo Karen: `https://cydia.akemi.ai/`) dan **`Filza File Manager`**.
2. Kirim file **`ZVMonitorPlus-iOS12-Jailbreak.ipa`** ke iPad (via AirDrop / Safari / Google Drive / USB).
3. Buka file `.ipa` tersebut di **Filza** → ketuk → tekan **Install** di pojok kanan atas.
4. Selesai! Ikon **ZV Monitor+** langsung muncul di Home Screen dan aktif selamanya.

### Opsi B — Tanpa Jailbreak (Pakai Sideloadly di Windows)
1. Colok iPad Mini 2 ke PC, buka **Sideloadly**.
2. Drag **`ZVMonitorPlus-iOS12-Unsigned.ipa`**, isi Apple ID, lalu klik **Start**.
3. Di iPad: **Settings → General → Device Management** → **Trust** Apple ID kamu.
   *(Catatan: tanpa jailbreak wajib refresh setiap 7 hari).*

---

## Cara Pakai di ZV-E10
1. Di **Sony ZV-E10**: **Menu → Network → Ctrl w/ Smartphone → On → Connection**.
2. Di **iPad Mini 2**: **Settings → Wi-Fi** → sambungkan ke hotspot `DIRECT-xxxx:ZV-E10`.
3. Buka app **ZV Monitor+** → ketuk **SRC (Source)** → pilih **Sony ZV-E10 Wi-Fi** → klik **Scan SSDP** atau langsung **Connect** (`192.168.122.1`).
4. Ketuk **LUT (Color)** untuk pilih preset (`Natural`, `S-Log3 → 709`, `Fix Sunny`, dll.) atau **Import .cube LUT** dari aplikasi Files iPad.
