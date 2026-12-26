# ADB Tools

一个简单的 ADB 和 Scrcpy 图形化工具（Flutter Windows 桌面应用）。

## 功能

- 通过 Wi-Fi 连接安卓设备，自动保存已连接设备 IP，下次可一键重连
- **扫码配对**（Android 11+）：屏幕上出二维码，手机「无线调试 → 使用二维码配对设备」扫一下即可，配对完自动连；老设备可切回 6 位配对码
- **一键切 Wi-Fi**：USB 在线时一个按钮完成 `tcpip` → 读 IP → `connect`，不用先手动开端口
- 设备行可把地址回填到顶部输入框，改端口 / 换地址重连不用手抄
- 使用 [Scrcpy](https://github.com/Genymobile/scrcpy) 投屏设备屏幕
- 安装 APK 文件至已连接设备
- 传输文件至已连接设备
- 一键[启动 Shizuku](https://shizuku.rikka.app/zh-hans/guide/setup/)
- 收录常用 adb 命令，可一键执行（`adb shell vm size`、`adb shell getprop service.adb.tcp.port` 等）
- 命令框除 `adb …` / `shell …` 外，还认 `scrcpy …`、`install <apk>`、`push <文件>`、`shizuku`、`brevent`、`tcpip` 这些关键字
- 每条 adb 命令都有超时（默认 120s，install 5 分钟、push 10 分钟），卡住会杀进程并说明，不会一直转圈
- **ADB 环境检测**（左下角图标）：列出 PATH 里所有 adb、各自版本号、以及运行中的 adb server 版本（含持有 5037 的进程来源），可一键切换执行命令用的 adb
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

推 tag（`v*`）时 GitHub Actions 也会自动构建、出 zip + setup.exe 并发 Release（`.github/workflows/build_and_artifact_windows.yml`）。

## 安装包（Inno Setup）

`scripts/installer.iss` 是 per-user 安装（装到 `%LOCALAPPDATA%\Programs\ADBTools`），支持无人值守：

```powershell
# 静默安装到自定义目录（静默时不建桌面图标，要图标加 /TASKS="desktopicon"）
.\adb-tools-windows-x.y.z-setup.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART `
    /DIR="D:\Apps\ADBTools" /LOG="install.log"
```

**升级时自带 adb / scrcpy 的处理：**

- 默认 **保留** 目标目录里已有的 `tools`（很多人会把手里的 platform-tools / scrcpy 换进去），只补缺失文件；
- 想跟随安装包覆盖，加 `/REPLACETOOLS`；
- 想强制保留（比如脚本化升级），加 `/KEEPTOOLS`。

**可选代码签名：** CI 里配好 `WIN_CERT_PFX_BASE64`（base64 的 pfx）和 `WIN_CERT_PASSWORD` 两个 Secrets 后，会自动用 `signtool` 签主程序和 setup.exe；没配就跳过，不影响出包。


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
