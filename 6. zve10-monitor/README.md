# ZV-E10 Monitor+ (Prototype untuk iPad Mini 2 iOS 12)

Prototipe monitor kamera ala **Monitor+** yang dirancang khusus agar ringan dan berjalan **fullscreen** di **Safari iOS 12 (iPad Mini 2)** tanpa perlu Mac, tanpa Xcode, dan langsung siap dites lewat simulator bawaan.

## Fitur Utama
- **Color Grading & LUT Real-time**:
  - Preset bawaan: `Natural`, `S-Log2 -> 709`, `S-Log3 -> 709`, `HLG -> 709`, `Fix Sunny` (menetralkan kontras/cast mode Sunny Weather), `Cinema Warm`.
  - Mendukung import file **3D LUT `.cube`** langsung dari browser.
  - Slider manual: `LUT Intensity`, `Exposure`, `Contrast`, `Saturation`, `Temp (WB)`, `Tint`.
- **Assist Tools**:
  - **Focus Peaking** (`Red`, `Green`, `Yellow` + sensitivitas).
  - **Zebra** (`85%`, `95%`).
  - **False Color** dengan legenda IRE.
  - **Luma Histogram** real-time.
  - **Performa iPad Mini 2**: pilihan resolusi olah (`Eco 480p`, `Balanced 640p`, `Crisp 854p`).
- **Frame Guides & Orientasi**: `16:9`, `9:16` (Reels/TikTok), `4:5` (IG Feed), `2.39:1` (Anamorphic), Grid `3x3` / `Cross` / `Diagonal`, `Mirror H` (Selfie), `Flip V`, `2x Focus Zoom` (double-tap layar), dan `Freeze Frame`.
- **3 Sumber Video**:
  1. **Cinema Simulator** (langsung jalan tanpa kamera, ada mode *Standard*, *Simulasi S-Log3 Flat*, dan *Simulasi Sunny* untuk tes koreksi warna).
  2. **Sony ZV-E10 Wi-Fi** (SSDP Discovery + PTP/IP + HTTP LiveView port `60152`).
  3. **PC USB Bridge** (`/sender.html` untuk kirim feed **USB Streaming** ZV-E10 atau layar PC via Wi-Fi lokal).

---

## 1. Cara Menjalankan di Windows
Klik dua kali file **`start-monitor.bat`**, atau jalankan lewat terminal:

```powershell
node "D:\1. DATABASE AI\6. zve10-monitor\server.js"
```

Terminal akan menampilkan alamat IP lokal PC kamu, misalnya:
- Buka di PC: `http://localhost:3000`
- Buka di **iPad Mini 2**: `http://192.168.x.x:3000`

### Agar Tampil Fullscreen di iPad Mini 2 (Tanpa Address Bar)
1. Pastikan iPad Mini 2 dan PC terhubung ke **Wi-Fi yang sama**.
2. Buka alamat `http://192.168.x.x:3000` di **Safari** iPad Mini 2.
3. Ketuk tombol **Share** (ikon kotak panah ke atas) → pilih **Add to Home Screen**.
4. Buka ikon **ZV Monitor+** dari Home Screen iPad.

---

## 2. Cara Tes Tanpa Kamera (Simulator)
1. Buka menu **Source** → pilih **Cinema Simulator**.
2. Pilih **Simulasi S-Log3 Flat** atau **Simulasi Sunny / Hijau**.
3. Buka menu **Color**, lalu coba preset **`S-Log3 -> 709`** atau **`Fix Sunny`** serta atur slider `Temp` / `Tint` / `Contrast`.
4. Coba nyalakan **Focus Peaking** & **Zebra** di menu **Tools** (bagian jendela terang akan memunculkan Zebra, dan lingkaran star chart / tepi objek akan memunculkan Peaking).

---

## 3. Cara Konek ke Sony ZV-E10 Mark I

### Opsi A — Via PC USB Bridge (Paling Stabil & Low Latency)
1. Di ZV-E10: nyalakan **USB Streaming** (atau pakai Capture Card ke PC).
2. Di Chrome/Edge PC, buka `http://localhost:3000/sender.html`, pilih kamera ZV-E10, lalu klik **Mulai Stream Kamera**.
3. Di iPad Mini 2, buka menu **Source → PC USB Bridge** (otomatis menerima stream).

### Opsi B — Via Wi-Fi Langsung ZV-E10
1. Di ZV-E10: **Menu → Network → Ctrl w/ Smartphone → On → Connection**.
2. Sambungkan Wi-Fi PC ke hotspot Wi-Fi ZV-E10.
3. Di menu **Source → Sony ZV-E10 Wi-Fi**, klik **Scan SSDP** atau langsung isi IP `192.168.122.1` lalu klik **Connect**.

---

## 4. Langkah Lanjutan (Tahap 2: Mandiri di iPad Jailbreak)
Setelah protokol ZV-E10 dan tuning warna di prototipe ini dirasa pas:
- **Cara cepat**: install `nodejs` / `python3` di iPad Mini 2 jailbreak (lewat Sileo/Cydia), jalankan langsung di dalam iPad sehingga tidak butuh PC lagi.
- **Cara native**: porting modul `sony-ptpip.js` + shader CoreImage LUT ke app native iOS 12 (`.ipa`) yang di-compile lewat GitHub Actions + Theos.
