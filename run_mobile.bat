@echo off
REM Runs the Flutter app on a connected Android phone (USB debugging enabled).
REM   run_mobile.bat        -> flutter run (debug, hot reload)
REM   run_mobile.bat apk    -> build release APK: mobile\build\app\outputs\flutter-apk\app-release.apk
cd /d "%~dp0mobile"
where flutter >nul 2>nul || (echo [ERROR] Flutter not found in PATH. & exit /b 1)
call flutter pub get
if /I "%1"=="apk" (
  call flutter build apk --release
  echo APK: %cd%\build\app\outputs\flutter-apk\app-release.apk
  exit /b
)
call flutter devices
call flutter run
