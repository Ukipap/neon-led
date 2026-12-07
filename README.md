# Neon — LED strip controller

> 🇷🇺 Русская версия: [README.ru.md](README.ru.md)

A cross-platform app (Android, macOS, Windows) for addressable LED strips on **Zengge** Wi-Fi/Bluetooth
controllers, the ones normally used with the SurpLife "Symphony" app (product 119). It replaces the stock
app without reflashing the controller: it talks to the controller over its own protocol, on the local
network or over Bluetooth.

## Features (stage 1)

- Finds controllers on the Wi-Fi network (UDP broadcast on port 48899) and over Bluetooth, or adds one by IP.
  A controller seen both ways is recognised by its MAC and isn't listed twice.
- Connection mode per device: **Auto** (Wi-Fi, falling back to Bluetooth), Wi-Fi only or Bluetooth only
- On/off, colour wheel with live preview, brightness, white presets, favourites
- Smooth transitions, 20 zones, **77 built-in effects**, 26 music modes driven by the controller's microphone
- Brightness limit (warning above 60%), colour calibration, LED count and chip type settings
- Device groups, restores the last state on start

## Download

Ready-made builds are produced by GitHub Actions on every push and stored in the
[`builds`](https://github.com/Ukipap/neon-led/tree/builds) branch:

- [Neon-Windows.zip](https://github.com/Ukipap/neon-led/raw/builds/Neon-Windows.zip)
- [Neon-macOS.zip](https://github.com/Ukipap/neon-led/raw/builds/Neon-macOS.zip) (Intel and Apple Silicon, macOS 12+)

For Android, build the APK from source (see below).

### Windows

1. Unzip the archive into a folder and run `neon.exe`.
2. If "Windows protected your PC" appears, click **More info → Run anyway** (the app isn't code-signed).
3. When Windows Firewall asks, allow access on **private networks**, or device discovery won't work.

### macOS

1. Open `Neon-macOS.zip` and drag **Neon** into **Applications**.
2. On first launch, right-click → **Open** → **Open**. If macOS still blocks it, go to
   **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
3. If it says the app is damaged, run this once in Terminal:
   ```bash
   xattr -cr /Applications/Neon.app
   ```
4. Allow Bluetooth and local network access when asked.

The phone, PC or Mac must be on the same Wi-Fi network as the controller. Bluetooth works without Wi-Fi
when you're within range.

## Build from source

### Requirements

- [Flutter](https://docs.flutter.dev/get-started/install) (stable channel)
- Android: Android Studio / Android SDK
- macOS build: a Mac with Xcode. Windows build: Visual Studio with the "Desktop development with C++" workload

### Run and build

```bash
git clone https://github.com/Ukipap/neon-led.git
cd neon-led
flutter pub get
flutter run                      # on a connected device or the current desktop

flutter build apk --release      # Android → build/app/outputs/flutter-apk/
flutter build windows --release  # Windows → build/windows/x64/runner/Release/
flutter build macos --release    # macOS → build/macos/Build/Products/Release/
```

### Tests

```bash
flutter test                     # protocol encoding tests
```

## Project structure

```
lib/
  main.dart, app_state.dart   app entry and state (shared_preferences)
  protocol/                   Zengge protocol: packet encoding, Wi-Fi (TCP/UDP) and Bluetooth links
  scenes_data.dart            effect / scene table
  ui/                         home page, device control page, widgets
.github/workflows/build.yml   macOS + Windows builds, published to the `builds` branch
```

## Credits and licenses

- Zengge protocol details and the effect table come from
  [lednetwf_ble](https://github.com/8none1/lednetwf_ble) (MIT License, © 8none1 and contributors).
- Bluetooth: [flutter_blue_plus](https://pub.dev/packages/flutter_blue_plus), FlutterBluePlus licence.
  It's free for personal use, but commercial use needs a paid licence.
