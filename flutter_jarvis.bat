@echo off
REM =========================================================
REM JARVIS Flutter App — Windows Setup & Run Script
REM =========================================================
REM Uses the bundled Dart SDK + flutter_tools.snapshot directly
REM since flutter.bat may have PATH issues on some systems.

SET DART=D:\flutter_windows_3.32.2-stable\flutter\bin\cache\dart-sdk\bin\dart.exe
SET SNAPSHOT=D:\flutter_windows_3.32.2-stable\flutter\bin\cache\flutter_tools.snapshot
SET APP_DIR=%~dp0jarvis_flutter

IF "%1"=="setup"   GOTO setup
IF "%1"=="run"     GOTO run
IF "%1"=="build"   GOTO build
IF "%1"=="analyze" GOTO analyze
IF "%1"=="clean"   GOTO clean
GOTO help

:setup
ECHO [JARVIS] Getting Flutter packages...
cd /d "%APP_DIR%"
"%DART%" run "%SNAPSHOT%" pub get
ECHO.
ECHO [JARVIS] Setup complete!
ECHO [JARVIS] Run 'flutter_jarvis.bat run' to start the app.
GOTO end

:run
ECHO [JARVIS] Starting Flutter app...
ECHO [JARVIS] Tip: Start the server first: python AI_Assistant\jarvis_grid_server.py
ECHO.
cd /d "%APP_DIR%"
"%DART%" run "%SNAPSHOT%" run
GOTO end

:build
ECHO [JARVIS] Building debug APK...
cd /d "%APP_DIR%"
"%DART%" run "%SNAPSHOT%" build apk --debug
ECHO.
ECHO [JARVIS] APK location:
ECHO         jarvis_flutter\build\app\outputs\flutter-apk\app-debug.apk
GOTO end

:analyze
ECHO [JARVIS] Analyzing code...
cd /d "%APP_DIR%"
"%DART%" run "%SNAPSHOT%" analyze
GOTO end

:clean
ECHO [JARVIS] Cleaning build artifacts...
cd /d "%APP_DIR%"
"%DART%" run "%SNAPSHOT%" clean
GOTO end

:help
ECHO.
ECHO  JARVIS Flutter App
ECHO  ==================
ECHO  Usage: flutter_jarvis.bat [command]
ECHO.
ECHO  Commands:
ECHO    setup    - Install Flutter packages (run first!)
ECHO    run      - Launch app on connected device/emulator
ECHO    build    - Build debug APK for Android
ECHO    analyze  - Run static code analysis
ECHO    clean    - Delete build artifacts
ECHO.
ECHO  Quick Start:
ECHO    1. flutter_jarvis.bat setup
ECHO    2. python AI_Assistant\jarvis_grid_server.py
ECHO    3. flutter_jarvis.bat run
ECHO.

:end
