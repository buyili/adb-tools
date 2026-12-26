# 更新日志

本文件记录 ADB Tools（Flutter 版）各版本的主要变更。格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循语义化版本。

分类：**新增**（feat）、**修复**（fix）、**变更**（重构 / 样式 / 交互调整）、**构建与发布**（CI、打包、脚本）。

## [0.11.2] - 2026-12-26

### 新增

- mDNS 发现的设备行在 `ip:port` 下方显示完整服务实例名（`adb-<序列号>-<随机后缀>`），与 `adb mdns services` 输出、手机端广播名对得上，不再只显示截断的序列号片段。
- 已连接设备行菜单新增「关闭 TCP/IP」：执行 `adb usb` 让 adbd 退回 USB 模式。不弹确认框直接执行，结果走分级 Toast；Wi-Fi 行会当场掉线，Toast 里说明已断开以及重新开端口的方式。

### 构建与发布

- 内置 adb 升级到 platform-tools 37.0.3（Windows / Linux / macOS 三平台同步替换 `adb`，Windows 另换 `AdbWinApi.dll`、`AdbWinUsbApi.dll`），adb 协议版本仍为 1.0.41。
- 内置 scrcpy 从 3.2 升级到 5.0.1（三平台同步替换 `scrcpy`、`scrcpy-server`、`scrcpy.1`）。Windows 侧换成 SDL3 + FFmpeg 9 那套 DLL（`SDL3.dll`、`avcodec-63`、`avformat-63`、`avutil-61`、`swresample-7`），删掉 3.2 的 `SDL2.dll`、`avcodec-61` 等旧依赖和已不再提供的 `scrcpy-console.bat`；`icon.png`、随包 adb 保持不变。投屏参数（`-s`、`-S`、`--show-touches`、`--stay-awake`、`-b`、`--max-size` 等）在 5.0.1 全部有效，视频仍默认走显卡硬解。

## [0.11.1] - 2026-12-26

### 修复

- 检查更新报「无法连接到 GitHub / Gitee」：GitHub API 限流时改走网页跳转取版本，去掉并不存在的 Gitee 通道，失败提示按限流 / 404 / 网络三类区分。

### 变更

- 关于对话框移除发布历史列表，一并删掉远端 changelog 拉取与入场动画组件。

### 构建与发布

- CI 发版拆成两个工作流：`build_and_artifact_windows.yml` 只出 zip + setup.exe 并上传 artifact，新增的 `release.yml` 复用该产物创建 / 更新 GitHub Release；说明优先取本文件的版本段落，缺失时用 GitHub 自动生成，发布会话支持按 run id 重发。

## [0.11.0] - 2026-12-26

### 新增

- ADB 环境检测面板：列出 PATH 中所有 adb 及各自版本、以及正在运行的 adb server 版本，可切换后续命令使用的 adb。
- 提示 UI 统一为右上角浮层 Toast：新增 AppToast 分级组件（成功 / 信息 / 警告 / 错误），替换全部 SnackBar 与裸 toastification 调用。

### 修复

- 设备轮询加超时与一次性重试：adb server 卡死时不再堆积客户端，设备列表也不会被清空。
- 卡死提示改用 MainPage 那层 ScaffoldMessenger，否则 SnackBar 落到根 messenger 上不显示。
- 投屏使用本应用解析到的 adb，不再出现面板、命令、scrcpy 各找一个 adb 的情况。
- 文件选择区空态提示块加边框，让可点击的投放区域有明确边界。

## [0.10.3] - 2026-12-24

### 变更

- 文件列表空态时仅中间提示块可点击打开选择器。
- 已连接设备行统一显示 Open TCP/IP 与 Connect over Wi-Fi 按钮。

## [0.10.2] - 2026-12-24

### 新增

- 补齐扫码配对、一键 Wi-Fi、命令关键字补全与命令超时，打包链与 Rust 版对齐。

## [0.10.1] - 2026-12-24

### 修复

- Windows 右键菜单：Icon 改为菜单项下的命名值，并清理旧的 Icon 子键。

## [0.10.0] - 2026-12-12

### 新增

- 命令日志条目支持重跑、回填、复制、查看完整输出，高危命令重跑前二次确认。
- 设备行 TCP/IP 按钮改为图标，并补齐设备行各操作的 tooltip。

### 构建与发布

- 发布脚本启动 flutter 时使用完整路径，避免命中旧副本导致构建失败。

## [0.9.0] - 2026-12-12

### 新增

- 通过 mDNS 发现局域网内开启了无线调试的设备，支持手动扫描。
- 支持 adb pair 配对无线调试设备。
- 设备按硬件标识识别，WiFi 地址变化不再新增记录；支持为设备设置自定义名称。
- mDNS 扫描过程展示状态，自动扫描间隔单独放宽到 30 秒，状态徽标按秒计时。
- 命令示例增加 `mdns check` 与 `mdns services`。

### 修复

- mDNS 列表过滤未解析出地址的广播，过滤 adb 自动连接产生的 `transport` 服务名。

### 变更

- 分区标题与 mDNS 状态徽标统一行高，实现垂直居中。

### 构建与发布

- 版本号统一取 pubspec / tag，安装包 VersionInfoVersion 改为四段数字。
- CI 固定 windows-2022 runner，绕开 Flutter 3.35.7 不支持 VS 2026 的问题；改用 git clone 安装 Flutter 3.35.7。

## [0.8.0] - 2026-12-09

### 新增

- 命令输入框 Shell 命令自动补全，数据源为 aShellYou 补全数据集的 Flutter 移植包。
- 命令解析方法与示例命令（含全屏 Activity 查询），并补充测试。
- 按钮提示文本；空命令时禁用执行按钮。

### 修复

- 修复自动补全的前缀拼接问题，以及补全逻辑误触发的问题。
- 修复空指针问题，移除不必要的空断言操作符。

### 构建与发布

- 支持用 Inno Setup 打 Windows 安装包。
- 按平台裁剪 adb/scrcpy 二进制，Windows 包体积降约六成。
- 发布脚本新增 `-NoTag`，支持只打包不打 tag。

## [0.7.0] - 2026-12-06

### 新增

- Windows 资源管理器右键菜单管理功能。
- 设备「更多」菜单，支持启动 Shizuku 与黑域。
- APK 拖拽区支持点击选择文件，基于 file_picker 支持多选。
- APK 列表项支持安装与推送，并优化按钮提示。

### 变更

- 重构左侧布局，理顺设备列表与 APK 拖拽区域的结构。
- APK 拖拽区补充鼠标指针样式反馈。

## [0.6.0] - 2026-12-04

### 新增

- 设备列表显示友好型号名。
- Enter Command 输入框增加实时命令预览。

## [0.5.0] - 2026-12-03

### 变更

- 发布历史改为远端拉取，并加入三层动效。

## [0.4.0] - 2026-12-02

### 新增

- 版本号增加 build number，界面显示与更新检查同步支持。
- 左下角新增退出按钮（带确认对话框）。

### 修复

- 升级 window_manager 到 0.5.2，修复 Windows DPI 变化等问题。
- 发布脚本改用 Start-Process 并重定向输出，绕过 NativeCommandError 干扰。

### 构建与发布

- tag push 自动发 Release。

## [0.3.0] - 2026-12-02

### 新增

- 版本更新检查。
- 关于对话框显示发布历史。
- 主界面右下角显示版本号，点击弹出 AboutDialog。
- 主题切换时同步更换 Windows 窗口图标。

### 修复

- 发布脚本：GitHub Release 说明以 UTF-8 发送避免乱码，release 已存在时容错处理。

## [0.2.0] - 2026-12-02

### 新增

- Windows 发布脚本 `release.ps1`，token 从 `.release.env` 读取，并补充使用文档。

### 修复

- 窗口标题栏明暗跟随应用主题。

## [0.1.x] - 2025 年

首个可用版本迭代，基础能力成型：

- adb 设备列表与定时刷新、无线（Wi-Fi）连接与历史记录。
- scrcpy 投屏集成与投屏参数配置。
- APK 安装、文件推送（默认推送到 `/sdcard/ADBTools`）。
- 启动 Shizuku、黑域等常用命令入口。
- 明暗主题切换（含跟随系统）、窗口管理。
- 右键菜单添加文件、重复文件提醒、启动时携带文件参数。
