# ADB Tools

一个简单的 ADB 和 Scrcpy 图形化工具（Flutter Windows 桌面应用）。

## 功能

- 通过 Wi-Fi 连接安卓设备，自动保存已连接设备 IP，下次可一键重连
- 使用 [Scrcpy](https://github.com/Genymobile/scrcpy) 投屏设备屏幕
- 安装 APK 文件至已连接设备
- 传输文件至已连接设备
- 一键[启动 Shizuku](https://shizuku.rikka.app/zh-hans/guide/setup/)
- 收录常用 adb 命令，可一键执行（`adb shell vm size`、`adb shell getprop service.adb.tcp.port` 等）
- **浅 / 深 / 跟随系统** 三种主题，主题切换时同步更换标题栏亮度和窗口图标
- 主界面右下角显示版本号，点击弹出关于对话框（含发布历史 + 一键远端版本检查）

## 开发环境

- Windows 10 / 11
- [Flutter](https://docs.flutter.dev/get-started/install/windows) stable
- Visual Studio 2022（勾选 **"使用 C++ 的桌面开发"** 工作负载）
- [Android Platform Tools](https://developer.android.com/tools/releases/platform-tools)（adb）≥ 1.0.41
- [Scrcpy](https://github.com/Genymobile/scrcpy) ≥ v3.2

```powershell
flutter doctor          # 确认 Windows 工具链就绪
flutter pub get
flutter run -d windows  # 或 VS Code Ctrl+Shift+B（tasks.json）
```

## 构建 Release

```powershell
flutter build windows --release
# 产物：build/windows/x64/runner/Release/ADBTools.exe
```

## 一键发布（发版到 GitHub / Gitee）

项目自带 `scripts/release.ps1`，一条命令完成构建 → 打包 → 打 tag → 推送 → 创建 Release + 上传资产。

**前置：**

1. 工作区干净（`git status` 无改动）
2. Token（三级 fallback，任选其一）：
   - 环境变量：`$env:GITHUB_TOKEN = "ghp_xxx"`
   - 仓库级：`scripts/.release.env`（KEY=VALUE 格式，已 `.gitignore`）
   - 用户级：`%USERPROFILE%\.adb-tools\release.env`
3. 本机有 VS C++ 工具链（`flutter doctor` 全部勾号）

**两步走：**

```powershell
# DryRun（只构建 + 打包 + 打本地 tag，不推送不上传）
.\scripts\release.ps1 -DryRun -Version 0.3.0

# 正式发布
.\scripts\release.ps1 -Version 0.3.0 -Note "Release v0.3.0 - 更新说明"
```

脚本根据 `git remote get-url origin` 自动识别 GitHub / Gitee。详细参数和常见问题见 [scripts/release-usage.md](scripts/release-usage.md)。

## 软件截图

### 主界面（浅色）
![mainPage_light](.README_images/mainPage_light.png)

### 主界面（深色）
![mainPage_dark](.README_images/mainPage_dark.png)

### 命令执行输出
![cmd output](.README_images/img.png)

## 项目由来

最初为了解决每次电脑连接安卓设备时复杂的操作步骤：插数据线主机位置不便；Wi-Fi 连接又记不住 IP。灵感来源于 [ADB Wi-Fi](https://github.com/y-polek/ADB-Wi-Fi)（Android Studio 插件，会记住 Wi-Fi 连接过的设备 IP，下次直接点 Connect）。其他功能都是在使用过程中遇到的方便自己的操作，逐渐添加进来。

## License

MIT
