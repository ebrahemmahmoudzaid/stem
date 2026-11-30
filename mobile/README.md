# SmartGrade mobile (Flutter, Android)

Material 3 app, and the **whole SmartGrade system**. It works fully offline:
* the camera captures the sheet;
* OpenCV reads it on the phone (`android/app/src/main/java/com/smartgrade/smartgrade/omr/`);
* it grades the sheet and stores everything in SQLite on the phone.

No internet, server or Raspberry Pi is needed. The Pi is an optional accessory.

```bat
flutter pub get
flutter run                 :: phone connected with USB debugging
flutter build apk --release :: build\app\outputs\flutter-apk\app-release.apk
```

## First launch
Nothing to configure. Create an exam, its answer key and students, then scan. Data stays on the phone.
Optional: under **Raspberry Pi** settings, enable the accessory and enter `<pi-ip>:8765`.

## OpenCV
The app uses the official OpenCV Android SDK (`org.opencv:opencv:4.10.0`, prebuilt, from Maven Central),
added in `android/app/build.gradle.kts`. The first build downloads it.
`android/app/proguard-rules.pro` keeps the OpenCV JNI classes in release builds.
`flutter build apk --split-per-abi` produces smaller per-device APKs.

## Android permissions (`android/app/src/main/AndroidManifest.xml`)
| Permission | Why |
|---|---|
| `INTERNET`, `ACCESS_NETWORK_STATE` | **Only** for the optional local Wi-Fi link to the Raspberry Pi. Grading never uses the network. |
| `CAMERA` | capture sheets. The runtime prompt appears the first time the Scan screen opens. |
| `READ_EXTERNAL_STORAGE` (maxSdk 32) | gallery picking on Android ≤ 12. Android 13+ uses the system photo picker, which needs no permission. |

Cleartext is allowed (`res/xml/network_security_config.xml`) because the Raspberry Pi link is a plain
`ws://` connection on the local Wi-Fi.

If the camera permission was denied permanently, enable it in Android Settings → Apps → SmartGrade → Permissions.
Picking a photo from the gallery works without the camera permission.

## Compatibility notes
* `minSdk` is at least 23.
* The code imports `package:flutter/material.dart`. Flutter ≥ 3.47 marks that import as deprecated in favour of
  `package:material_ui`, but it still works, and keeping it lets the app also build on older Flutter versions.
  The lint is silenced in `analysis_options.yaml`.
* Dependency ranges are wide, so `flutter pub get` picks versions that match your SDK.

## Screens
Splash · Dashboard (stats, operating mode, pending reviews) · Students · Exams · Answer key ·
Scan (camera, capture, retake, gallery, exam and student selection, Pi status, auto-capture) ·
OMR Processing (step-by-step, retry without retaking) · Result (score, bars, per-question review, tap a
question to correct it, captured and rectified sheet) · Scan History · Manual Review queue ·
Raspberry Pi settings (address, timeout, live status, LED) · Settings (OpenCV status, camera, optional sync URL).

## Tests
```bat
flutter pub get
flutter test
```
28 tests, covering grading, SQLite persistence across reopen, the OMR channel, Pi connect, timeout,
drop, heartbeat and reconnect, and the offline scan pipeline fed with real Java OpenCV engine output.
The OMR engine itself is tested against the Python engine by `backend/tests/test_android_omr_parity.py`.
