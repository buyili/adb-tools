# release.ps1 用法

> 自动完成 Flutter Windows Release 构建 → 打包 → 打 Git tag → 推送 → GitHub / Gitee Releases 发布

脚本路径：`scripts/release.ps1`（PowerShell，无需额外 CLI 工具，只用到 PowerShell 5 自带的 `Invoke-RestMethod` 和 HttpClient）。

---

## 前置条件

| 条件 | 检查方式 |
|------|----------|
| 工作区干净 | `git status --porcelain` 无输出，脚本会自动拦截脏工作区 |
| VS C++ 工具链 | `flutter doctor` 里 `Visual Studio - develop Windows apps` 勾号 |
| Inno Setup 6（仅 `-Package` 需要） | `ISCC.exe` 可被找到：脚本自动探测常见安装目录、PATH 和卸载注册表，也可用 `$env:ISCC_PATH` 指定 |
| GitHub 或 Gitee Token | 见下 |
| origin 已配置 | `git remote -v` 指向 `github.com/...` 或 `gitee.com/...` |

> 安装 Inno Setup：`winget install -e --id JRSoftware.InnoSetup`（或 `choco install innosetup`）。不带 `-Package` 时脚本不依赖它。

### Token

支持三级 fallback，按以下优先级查找（先匹配到就用）：

1. **当前 PowerShell 会话环境变量**：`$env:GITHUB_TOKEN` / `$env:GITEE_TOKEN`
2. **仓库级配置**：`scripts/.release.env`（跟随项目，已加入 `.gitignore` 不会被提交）
3. **用户级配置**：`%USERPROFILE%\.adb-tools\release.env`（跨项目共享）

三种写法任选其一。

**方式 A — 会话环境变量**（适合一次性发布）：

```powershell
# GitHub
$env:GITHUB_TOKEN = "ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
# Gitee
$env:GITEE_TOKEN = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
```

**方式 B — 配置文件**（推荐长期用）：

```powershell
# scripts/.release.env
GITHUB_TOKEN=ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
# 或同时写（脚本自动识别 origin，只取对应平台）
GITEE_TOKEN=xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
```

文件格式简单：每行 `KEY=VALUE`，`#` 开头的是注释，空行忽略，可选单/双引号包裹值。

Token scope：GitHub 需 `repo` 或 `public_repo`；Gitee 需 `projects` + `user_info`。

> ⚠️ 仓库级 `scripts/.release.env` 已加入 `.gitignore`，绝不要手动把它加进 git。用户级 `~/.adb-tools/release.env` 更安全，因为完全不在仓库里。

---

## 基本用法

```powershell
# 0. 设置 token（新开的 PowerShell 会话里只影响当前窗口）
$env:GITHUB_TOKEN = "ghp_xxx"

# 1. 先 DryRun：验证构建、打包、tag 都没问题（最推荐的安全步骤）
.\scripts\release.ps1 -DryRun -Version 0.2.0

# 2. 正式发布：构建 + 推送 tag + 上传 Release
.\scripts\release.ps1 -Version 0.2.0 -Note "Release v0.2.0"
```

Tag 固定命名为 `v<Version>`（带 v 前缀），annotated tag 内容自动包含：

- Release note
- zip 文件名、大小、sha256

---

## CI 发版（GitHub Actions）

推 tag 之后，云端也会发一次版，构建和发布分在两个工作流里：

| 工作流 | 职责 |
|--------|------|
| `build_and_artifact_windows.yml` | `flutter build windows --release` → 裁剪 → zip + setup.exe → 上传 artifact。tag 构建额外写 `release-meta.json`；主分支构建没有这个文件，因此不会发版 |
| `release.yml` | 构建成功后按 run-id 取回 artifact，创建 GitHub Release。说明优先取 `CHANGELOG.md` 里 `## [<version>]` 段落，取不到则用 GitHub 自动生成的说明；tag 带 `-`（如 `v0.12.0-beta.1`）标为 prerelease |

**重发**：Actions → Release → Run workflow，填那次构建的 run id（在该 run 页面 URL 里，形如 `/actions/runs/<run_id>`）。已存在的 Release 会更新说明并 `--clobber` 覆盖同名资产。

和本脚本的关系：脚本推 tag + 自己创建 Release，CI 随后也会发同版本 —— 两者不冲突（CI 走「已存在则覆盖」分支），但同一版本会被写两次，最终资产以 CI 构建结果为准。只想让 CI 发版时，本地到「推 tag」这一步就停下即可。

---

## 参数详解

| 参数 | 类型 | 必填 | 说明 |
|------|------|------|------|
| `-Version` | string | 否 | 版本号（如 `0.2.0`）。不传则从 `pubspec.yaml` 的 `version:` 自动读取，去掉 `+build` 后缀 |
| `-Note` | string | 否 | Release 说明，支持 Markdown。默认 `"Release v<Version>"` |
| `-DryRun` | switch | 否 | **只构建 + 打包 + 打本地 tag**，不推送、不上传。发布前务必跑一次 |
| `-SkipBuild` | switch | 否 | 跳过 `flutter build`，复用现有 `build/windows/x64/runner/Release` 目录重新打包/tag/upload |
| `-Package` | switch | 否 | 额外用 `scripts/installer.iss` 打一个 Inno Setup 安装包 `adb-tools-windows-<版本>-setup.exe`，与 zip 一起上传到 Release |
| `-KeepAllPlatforms` | switch | 否 | 跳过默认的按平台裁剪（`scripts/trim-assets.ps1`），出带全部平台 adb/scrcpy 的胖包（约 +30 MB） |
| `-NoTag` | switch | 否 | 只打包：构建 + 裁剪 + zip + 安装包，然后停下。不打 tag、不推送、不上传，同时跳过"工作区必须干净"和"tag 已存在"两道校验 |

### 参数组合示例

```powershell
# 最简 DryRun（版本自动从 pubspec.yaml 取）
.\scripts\release.ps1 -DryRun

# 指定版本 + 自定义说明
.\scripts\release.ps1 -Version 0.2.1 -Note "修复浅色模式下标题栏按钮不可见的问题"

# 跳过构建：上次已经跑过 flutter build，直接重新发布
.\scripts\release.ps1 -SkipBuild -Version 0.2.0

# 跳过构建 + DryRun
.\scripts\release.ps1 -SkipBuild -DryRun

# 同时产出 zip 和安装包（需要 Inno Setup）
.\scripts\release.ps1 -Package -Version 0.8.1

# 只验证打包，不发布
.\scripts\release.ps1 -Package -SkipBuild -DryRun

# 只打包，连 tag 都不打（版本已发布过、或 pubspec 还没提交时用）
.\scripts\release.ps1 -Package -NoTag -SkipBuild
```

---

## 安装包（`-Package`）

`-Package` 调用 `scripts/installer.iss`（Inno Setup 6）生成 setup.exe，与 zip 并列上传到同一个 Release。行为要点：

- 装到 `%LOCALAPPDATA%\Programs\ADBTools`，**per-user、不需要管理员权限**，和 `lib/utils/shell_menu_utils.dart` 只写 `HKCU` 的设计一致
- 带开始菜单项、可选桌面快捷方式、控制面板卸载入口；卸载时清空安装目录（程序自己写的日志/缓存一并删掉）
- **不注册任何文件关联**：资源管理器右键菜单由程序运行时自己写 `HKCU\Software\Classes\*\shell`，安装包再写一遍会重复
- 安装目录结构必须保持 `data\flutter_assets\assets\exec\win` 原样 —— `lib/utils/setup.dart` 就是拿它拼 adb / scrcpy 路径的，所以打包不能拍平成单文件 exe
- 界面默认英文；把 `ChineseSimplified.isl` 丢进 Inno Setup 的 `Languages\` 目录，再取消 `.iss` 里 `[Languages]` 那行注释即可启用中文
- 想改 AppId / 发布者 / 默认目录，直接改 `scripts/installer.iss` 顶部；版本号和路径由脚本通过 `/D` 传入，不需要手改

---

## 体积处理（按平台裁剪）

`pubspec.yaml` 的 `assets:` 是全局且递归的，Flutter 没有"按平台声明资产"的能力，所以 `assets/exec/linux`、`assets/exec/mac-*` 的 adb / scrcpy 会被打进 Windows 包——而 Windows 端只用 `assets/exec/win`。

| 目录 | 原始 | 压缩后 | Windows 需要 |
|------|------|--------|--------------|
| `exec/linux` | 37.2 MB | 12.6 MB | 否 |
| `exec/mac-aarch64` | 20.1 MB | 8.6 MB | 否 |
| `exec/mac-x86_64` | 22.8 MB | 9.3 MB | 否 |
| `exec/win` | 15.5 MB | 6.8 MB | 是 |

`scripts/trim-assets.ps1` 在打包前删掉非目标平台目录，只动 `build/` 里的产物，不碰仓库和 pubspec：

```powershell
# release.ps1 自动调用；也可单独跑
.\scripts\trim-assets.ps1 -Platform win
.\scripts\trim-assets.ps1 -Platform win -ReleaseDir "build\windows\x64\runner\Release"
.\scripts\release.ps1 -KeepAllPlatforms -DryRun   # 故意出全平台胖包
```

要点：

- 只影响发布产物，`flutter run`、debug 构建、macOS/Linux 构建都不受影响
- 删的是构建目录里的文件，是**就地**操作；之后要出全平台包，先重新 `flutter build`（或当初就别裁）
- 将来给 macOS/Linux 加打包时，把 `-Platform` 换成 `mac-aarch64` / `mac-x86_64` / `linux`，并传对应的 `-ReleaseDir`
- 只瘦产物不瘦仓库：`.git` 历史里的二进制 blob 还在，真要瘦仓库得上 `git filter-repo` 重写历史

---

## 脚本执行流程

```
┌─ 1. 校验 ─────────────────────────────────────┐
│  · 工作区 git status                            │
│  · 版本号（pubspec.yaml 或 -Version）            │
│  · tag 是否已存在                                 │
└─────────────────┬──────────────────────────────┘
                  ▼
┌─ 2. 构建 ─────────────────────────────────────┐
│  flutter build windows --release                │
│  （-SkipBuild 时跳过）                          │
└─────────────────┬──────────────────────────────┘
                  ▼
┌─ 3. 打包 ─────────────────────────────────────┐
│  trim-assets.ps1 裁掉非 win 的 adb/scrcpy       │
│  build/windows/x64/runner/Release/*            │
│      → dist/adb-tools-windows-0.2.0.zip        │
│  -Package 时再跑 ISCC（scripts/installer.iss）   │
│      → dist/adb-tools-windows-0.2.0-setup.exe  │
│  输出 sha256                                    │
└─────────────────┬──────────────────────────────┘
                  ▼
┌─ 4. Tag ──────────────────────────────────────┐
│  git tag -a v0.2.0 -m "..."                    │
└─────────────────┬──────────────────────────────┘
                  ▼
            DryRun? ──Yes──▶ 结束（不推送不上传）
                  │
                 No
                  ▼
┌─ 5. 推送 ─────────────────────────────────────┐
│  git push origin v0.2.0                         │
└─────────────────┬──────────────────────────────┘
                  ▼
┌─ 6. 创建 Release ─────────────────────────────┐
│  识别 origin → GitHub API / Gitee API            │
│  POST /repos/{owner}/{repo}/releases            │
└─────────────────┬──────────────────────────────┘
                  ▼
┌─ 7. 上传资产 ─────────────────────────────────┐
│  zip (+ setup.exe) → Release assets             │
└─────────────────┬──────────────────────────────┘
                  ▼
              完成 ✅
```

---

## 输出样例（DryRun）

```
==> Check working tree...
    Worktree clean
    Version=0.2.0  Tag=v0.2.0
==> Skip build (-SkipBuild)
==> Create zip package...
    Artifact = adb-tools-windows-0.2.0.zip  48.32 MB  sha256=7b3e943f...
==> Create installer package (Inno Setup)...
    ISCC = C:\Users\me\AppData\Local\Programs\Inno Setup 6\ISCC.exe
    Artifact = adb-tools-windows-0.2.0-setup.exe  29.7 MB  sha256=1c93ab77...
==> Create annotated tag v0.2.0
    Tag created locally
    [warn] -DryRun: skip push and release upload

Artifacts:
  adb-tools-windows-0.2.0.zip                   48.32 MB  D:\...\dist\adb-tools-windows-0.2.0.zip
  adb-tools-windows-0.2.0-setup.exe             29.7 MB   D:\...\dist\adb-tools-windows-0.2.0-setup.exe

Next steps:
  git push origin v0.2.0
  Provide token via env var, scripts/.release.env,
  or ~/.adb-tools/release.env, then rerun WITHOUT -DryRun
```

---

## 常见错误

| 报错 | 原因 | 处理 |
|------|------|------|
| `Dirty worktree - commit or stash first` | 有未提交改动 | 提交或 `git stash` 后再跑 |
| `Tag vX.Y.Z already exists` | 本地 tag 已存在（版本号没推进就重复发布） | `git tag -d vX.Y.Z` 删掉旧 tag 后再发；只想验证打包就用 `-NoTag`；正常流程应先 bump `pubspec.yaml` 到新版本 |
| `flutter build failed (非零)` | 构建失败 | `flutter doctor` 检查 C++ 工具链；若指向旧 VS 路径，删 `build/windows` 重跑 |
| `Unknown origin URL: ...` | origin 不是 github.com / gitee.com | `git remote set-url origin https://github.com/xxx/xxx.git` |
| `Missing GITHUB_TOKEN / GITEE_TOKEN` | 三级 fallback 都没找到 | 重新 `$env:GITHUB_TOKEN = "..."`，或写入 `scripts/.release.env` / `~/.adb-tools/release.env` |
| `Upload asset failed: 403` | token scope 不够 | GitHub 用 `repo` 或 `public_repo`；Gitee 用 `projects + user_info` |
| `ISCC.exe (Inno Setup 6) not found` | 没装 Inno Setup，或装在非标准路径 | `winget install -e --id JRSoftware.InnoSetup`，或 `$env:ISCC_PATH = "D:\...\ISCC.exe"` |
| `ISCC failed (exit=N)` | `.iss` 编译报错（多为 SourceDir 不存在或图标缺失） | 看脚本打印的最后 20 行和临时日志；先确认 `build/windows/x64/runner/Release/ADBTools.exe` 存在 |
| `trim-assets.ps1 failed: exec dir not found` | 还没构建，或 `-ReleaseDir` 指错 | 先 `flutter build windows --release`，或检查路径下是否有 `data\flutter_assets\assets\exec` |
| `trim-assets.ps1 failed: target platform 'win' not found` | 构建目录里没有 win 目录（比如复用了被裁过的目录） | 重新 `flutter build windows --release` 再打包 |
| 上次 DryRun 的 tag 没删 | 手动清理 | `git tag -d vX.Y.Z`；`Remove-Item -Recurse -Force dist` |

---

## 产物位置

| 类型 | 路径 |
|------|------|
| Release exe 目录 | `build/windows/x64/runner/Release/` |
| Zip 包（脚本输出） | `dist/adb-tools-windows-<version>.zip` |
| 安装包（`-Package` 时） | `dist/adb-tools-windows-<version>-setup.exe` |
| Inno Setup 脚本 | `scripts/installer.iss` |
| 平台裁剪脚本 | `scripts/trim-assets.ps1` |
| Git tag | `v<Version>`（带 v 前缀） |

注意：`dist/` 是临时产物，脚本**不会**自动清理（DryRun 后请手动 `Remove-Item -Recurse -Force dist`）。`build/` 在 `.gitignore` 里。

---

## 编码说明

脚本本身用纯 ASCII 编写，规避 PowerShell 5 在非 UTF-8 环境下解析中文字符串出错的问题。运行时输出全为英文。用户传入的 `-Note` 参数可以包含中文，会原样写进 tag message 和 Release body。