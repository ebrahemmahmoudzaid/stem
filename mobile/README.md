# SmartGrade mobile (Flutter, Android)

Material 3 app for SmartGrade. It needs the backend running on your PC and reachable over Wi-Fi.

```bat
flutter pub get
flutter run                 :: phone connected with USB debugging
flutter build apk --release :: build\app\outputs\flutter-apk\app-release.apk
```

## First launch
Open **Settings** and enter `http://<your-PC-LAN-IP>:8000` (from `run_backend.bat` or `ipconfig`), then tap **Test**.
`localhost` will not work: on the phone it refers to the phone itself.

## Android permissions (`android/app/src/main/AndroidManifest.xml`)
| Permission | Why |
|---|---|
| `INTERNET`, `ACCESS_NETWORK_STATE` | REST + WebSocket to the backend |
| `CAMERA` | capture sheets. The runtime prompt appears the first time the Scan screen opens. |
| `READ_EXTERNAL_STORAGE` (maxSdk 32) | gallery picking on Android ≤ 12. Android 13+ uses the system photo picker, which needs no permission. |

Cleartext HTTP is enabled through `res/xml/network_security_config.xml` and `usesCleartextTraffic`, because
the development backend is plain `http://` on the LAN. Remove both for production and use HTTPS.

If the camera permission was denied permanently, enable it in Android Settings → Apps → SmartGrade → Permissions.
Picking a photo from the gallery works without the camera permission.

## Compatibility notes
* `minSdk` is at least 23.
* The code imports `package:flutter/material.dart`. Flutter ≥ 3.47 marks that import as deprecated in favour of
  `package:material_ui`, but it still works, and keeping it lets the app also build on older Flutter versions.
  The lint is silenced in `analysis_options.yaml`.
* Dependency ranges are wide, so `flutter pub get` picks versions that match your SDK.

## Screens
Splash → Dashboard · Students (add/edit/delete/search) · Exams (create/edit/delete) → Answer key ·
Scan (camera preview, capture, retake, gallery, exam/student selection, upload progress, errors, auto-capture on
Pi `PAPER_DETECTED`) · Results (filter by exam) → Result detail (score, progress bars, per-question review in
green/red/grey/amber, PDF report) · Settings (server URL, Pi and hardware status, LED control, camera options).
