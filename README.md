# Retro E72

A Nokia E72 that runs inside a Flutter app. The phone starts from its own, real firmware, with its menus, web browser, camera, memory card
and the Symbian and Java apps you install (`.sis`, `.sisx`, `.jar`).

| First start | The phone | Installing and playing |
|:---:|:---:|:---:|
| <img src="images/setup.png" width="250" alt="The setup page: memory card folder, ROM package, look"> | <img src="images/home.png" width="250" alt="The E72's home screen in the app"> | <a href="images/demo.mp4"><img src="images/demo.gif" width="250" alt="A game is installed from the memory card, then three games are opened"></a> |

The last one is at twice the speed; [the video](images/demo.mp4) is at the real one, recorded on a Samsung Galaxy A51.

**There is no Nokia firmware in this repository, and it is not provided.** You need a ROM package made from your own E72.

This project is not affiliated with or endorsed by Nokia. Nokia and E72 are names of their owners.

## What is here

| | |
|---|---|
| `lib/`, `android/`, `ios/` | the Flutter app, with its source |
| `core/` | the emulation itself, **as built libraries only**, without source |

There are libraries for Android (arm64, x64), iPhone (arm64) and the iOS Simulator (arm64, x64). An arm64 Android phone is the one to use:
32 bit Android phones are not supported: the APK does not install there. Real iPhones cannot translate the phone's code as it runs and are very slow.

## Build

You need Flutter (Dart 3.14 or later). The app runs on 64 bit phones with Android 7.0 or later.

```bash
flutter pub get
```

```bash
sh tool/release_apk.sh
```

It writes `release/retro_e72-<version>.apk`, with the version of `pubspec.yaml`.

(A plain `flutter build apk` stops: it asks for 32 bit phones too. The script builds for arm64 only, and from a neutral copy, so that
your home directory is not in the app. For a debug run, `flutter run` is fine.)

## First start

The first time the app opens, choose a folder for the memory card, choose the ROM package (`.zip`) or enter a link to it, and tap Start.

## What works

- Two speeds, chosen at the first start or in Settings: that of the real E72, or, on a strong arm64 device, up to twice that.
- Two looks: the picture of an E72 whose keys you touch, or a large screen over plain keys.
- Photos, video recording, music, the whole QWERTY keyboard.
- The memory card is a folder on your device: what is added, changed or deleted on one side follows on the other.
  Best is a folder just for the phone: it keeps files of its own there (`Private`, `Images`, ...), and a file deleted on the phone is deleted in the folder too.
  The card holds 1 GB; what does not fit stays in the folder and is named in Settings.
- The Internet, HTTPS included, through the simulated SIM's 3.5G or the WLAN "RetroJar" that the phone finds. Both use this device's own connection.
- The phone is saved by itself and goes on where it was when the app opens again.

Not there: real calls and messages (they are simulated, nothing leaves the app), Bluetooth connections (it switches on and off and
searches, but finds nobody), a touch screen.

## Third party software

`core/` contains mbedTLS 2.28 (Apache License 2.0, `core/LICENSE.mbedtls`).
