# AGENTS.md

Panduan singkat untuk agent yang bekerja di repo ini.

## Ringkasan proyek
- **T1Driver** adalah app menu-bar macOS (Swift, AppKit) untuk membuat touchpad Windows Precision Touchpad (terutama ProtoArc T1/T1 Plus) berfungsi di macOS.
- App membaca HID report dari touchpad via IOKit HID, menerjemahkannya jadi gesture, lalu mem-post event mouse/scroll/keyboard via CoreGraphics.
- Target: macOS 13+, universal binary (arm64 + x86_64). Bundle ID: `local.T1Driver`.

## Struktur kode
- `Sources/main.swift` — entry point app, status bar menu, permission checks, wiring komponen.
- `Sources/Touchpad.swift` — discovery device HID (Digitizer / Touch Pad usage), open/configure device, parsing report jadi `Frame`/`Contact`.
- `Sources/HIDDescriptor.swift` — parser HID report descriptor + `PTPLayout` (lokasi field tip/confidence/x/y/contact count/scan time/button/mode).
- `Sources/GestureEngine.swift` — state machine gesture (pointer move, tap, click, drag, two-finger scroll+momentum, pinch, 3/4-finger swipe).
- `Sources/EventOutput.swift` — posting CGEvent (pointer move, button, scroll, pinch gesture event type 29, key press).
- `Sources/Support.swift` — logging (`~/Library/Logs/T1Driver.log`), default setting, snapshot `Tuning`.
- `Resources/Info.plist` — bundle metadata (`LSUIElement` menu-bar app).
- `build.sh` — build `.app` universal, ad-hoc codesign; `--install` copy ke `~/Applications` dan launch.

## Build & run
```bash
./build.sh            # build ke build/T1Driver.app
./build.sh --install  # build + install ke ~/Applications + launch
```
- Butuh Xcode Command Line Tools (`xcode-select --install`).
- Tidak ada test suite otomatis saat ini; verifikasi manual di device.

## Cara kerja penting (jangan rusak)
- Device dikonfigurasi ke mode touchpad dengan feature report `Input Mode = 3` (`0x0D_0052`) di `HIDDescriptor.swift`/`Touchpad.swift`.
- Touchpad bisa kirim frame multi-contact secara hybrid (beberapa report per frame); logika penggabungan ada di `TouchpadDevice.handle/emit`.
- `GestureEngine` memakai satu session dari finger-down pertama sampai lift terakhir; banyak perilaku bergantung pada `sessionFingers`, `sessionTravel`, `sessionHadClick/Gesture`.
- Pinch dipost sebagai gesture event privat macOS (type 29/subtype zoom) di `EventOutput.magnify`; ini bergantung pada API undocumented.
- Permission yang dibutuhkan: **Input Monitoring** (membaca HID) dan **Accessibility** (mem-post event). Rebuild menjaga permission karena codesign memakai designated requirement berbasis bundle ID.

## Konvensi perubahan
- Jaga perubahan kecil dan konsisten dengan gaya Swift yang ada (struct/class sederhana, state eksplisit, tanpa dependency baru).
- Tambahkan setting baru lewat `Settings.register()` + field di `Tuning` + wiring di menu (`main.swift`) bila user-facing.
- Untuk perilaku gesture baru, pertimbangkan interaksi dengan mode yang sudah ada: tap-vs-drag, click+drag, scroll, pinch, swipe, palm/resting edge.
- Gunakan `Log.info`/`Log.debug` untuk diagnostics; hindari spam log saat debug off.
- Jangan menambah entitlement/behavior yang meminta permission lebih luas tanpa alasan jelas.

## Checklist verifikasi manual
- Pair/open touchpad terdeteksi; icon menu bar aktif saat permission lengkap.
- 1 jari move, click fisik, tap (1/2/3 jari), tap-then-drag, hold-drag.
- 2 jari scroll + momentum + natural scrolling toggle.
- Pinch zoom di app yang mendukung (Safari/Preview/Photos).
- 3/4 jari swipe arah kiri/kanan/atas/bawah.
- Tidak ada pointer jump saat palm/resting edge / saat click pad.
- Cek `~/Library/Logs/T1Driver.log` dengan Debug Logging untuk report/gesture baru.
