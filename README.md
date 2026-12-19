<p align="center"><img src="app-icon.png" width="110" alt="10 app icon"></p>
<h1 align="center">10</h1>
<p align="center">One phone app for my home stations: <b>10 FM</b> radio, <b>10 TV</b> and <b>Control Center</b>.</p>
<p align="center"><a href="../../releases/latest"><b>Download for Android (APK) or iPhone (IPA)</b></a></p>

---

## What it does

| | |
|---|---|
| 📻 **10 FM** | Listen to the radio, also in the background with lock-screen and notification controls. See what is playing, what is next and how many people listen. Like or dislike a song, request a song or send a message. |
| 📺 **10 TV** | Watch the live TV stream (HLS), the programme guide and breaking news. Fullscreen in landscape. |
| 🖥️ **Kompiuteris** | Opens [Control Center](https://github.com/Vakajank-cy/control-center) to see and control the home PC (needs Tailscale or the home Wi-Fi). |

The app is in Lithuanian, English and Russian: it follows the phone's language (the web and computer versions have a language picker).

## Saves mobile data

- Nothing plays until you press play. A pause stops the stream completely.
- 10 TV uses about 1 GB per hour, so on mobile data the app asks first. It stops by itself when you leave the app.
- Radio and TV never play at the same time.
- Information refreshes only for the open tab and only while the app is on screen: every 15 s on Wi-Fi, every 30 s on mobile data.
- Settings show how much data the app used this month.

## Install

**Android:** download `10.apk` from **Releases** on your phone (Android 7 or newer), open it and allow installing from this source when asked.

**iPhone:** download `10.ipa` from **Releases** and install it with [AltStore](https://altstore.io) or [Sideloadly](https://sideloadly.io) (iOS 15 or newer). The iPhone app is written in SwiftUI and lives in [`ios/`](ios).

**Windows, Mac, Linux:** the same release has a computer version: `10-Setup-x.y.z.exe` (Windows installer), `10-x.y.z-mac-arm64.dmg` / `-mac-x64.dmg` (Mac), `10-x.y.z-linux-x64.AppImage` or `.deb` (Linux). It is made from [`web/index.html`](web).

**Browser:** open https://vakajank-cy.github.io/10-app/ (some song and TV information may not show in a browser; the apps show everything).

## Build

**Android** (Android SDK 35, JDK 17+):

```bash
./gradlew assembleRelease
```

Release signing reads `TEN_KEYSTORE` and `TEN_KS_PASS` from the environment. In GitHub Actions, set the secrets `KEYSTORE_BASE64` and `KEYSTORE_PASSWORD`.

**iPhone** (a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen)):

```bash
cd ios && xcodegen generate && open Ten.xcodeproj
```

The [Build](.github/workflows/build.yml) workflow builds both on every push and publishes them when started with a release tag.

Made with Kotlin, AndroidX Media3 (ExoPlayer) and Material Components on Android, and SwiftUI, AVKit and WebKit on iPhone.

## License

[MIT](LICENSE) © 2026 Vakaris Jonas Jankauskas
