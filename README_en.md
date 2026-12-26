# ADB Tools

A simple GUI for ADB and Scrcpy (Flutter Windows desktop app).

## Features

- Wi-Fi connection to Android devices with auto-saved IPs — one-click reconnect
- Screen mirroring via [Scrcpy](https://github.com/Genymobile/scrcpy)
- Install APK files to connected devices
- Push/pull files between PC and device
- One-click [Shizuku](https://shizuku.rikka.app/) launcher
- Preset adb commands (e.g. `adb shell vm size`, `adb shell getprop service.adb.tcp.port`) — click to run
- **ADB environment check** (bottom-left icon): lists every adb on `PATH` with its version, shows the running adb server version (and which process owns port 5037), and lets you switch the adb used to run commands
- **Light / Dark / Follow System** themes, with window title-bar brightness and app icon synchronized
- Version chip in the bottom-right corner — click for About dialog with release history and remote update check

## Prerequisites

- Windows 10 / 11
- [Flutter](https://docs.flutter.dev/get-started/install/windows) stable
- Visual Studio 2022 with **"Desktop development with C++"** workload
- [Android Platform Tools](https://developer.android.com/tools/releases/platform-tools) (adb) ≥ 1.0.41
- [Scrcpy](https://github.com/Genymobile/scrcpy) ≥ v3.2

```powershell
flutter doctor          # Make sure the Windows toolchain is all green
flutter pub get
flutter run -d windows  # or VS Code Ctrl+Shift+B (tasks.json)
```

## Build Release

```powershell
flutter build windows --release
# Output: build/windows/x64/runner/Release/ADBTools.exe
```

## One-click Release (GitHub / Gitee)

`scripts/release.ps1` builds → zips → tags → pushes → creates a Release and uploads the asset — one command.

**Prerequisites:**

1. Clean working tree (`git status` shows nothing)
2. Token (3-level fallback, pick any):
   - Env var: `$env:GITHUB_TOKEN = "ghp_xxx"`
   - Repo level: `scripts/.release.env` (KEY=VALUE, already `.gitignore`d)
   - User level: `%USERPROFILE%\.adb-tools\release.env`
3. VS C++ toolchain (all green in `flutter doctor`)

**Two-step flow:**

```powershell
# DryRun (build + zip + local tag, no push / no upload)
.\scripts\release.ps1 -DryRun -Version 0.3.0

# Publish
.\scripts\release.ps1 -Version 0.3.0 -Note "Release v0.3.0 - changelog here"
```

The script auto-detects GitHub vs. Gitee from `git remote get-url origin`. Full options and FAQ in [scripts/release-usage.md](scripts/release-usage.md).

## Screenshots

### Main window (light)
![mainPage_light](.README_images/mainPage_light.png)

### Main window (dark)
![mainPage_dark](.README_images/mainPage_dark.png)

### Command output
![cmd output](.README_images/img.png)

## License

MIT
