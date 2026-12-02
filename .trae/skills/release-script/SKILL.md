---
name: release-script
description: Build Flutter Windows release artifacts and publish them to GitHub or Gitee Releases. Use when the user asks to release, publish, or ship a new version. Do not use for dev or debug builds, or for mobile releases.
---

# Release Script

本仓库自带 Windows Release 发布脚本：`scripts/release.ps1`。一条命令完成构建 → 打包 → 打 tag → 推送 → 上传 Release 资产。

## 触发条件

用户提到发布（release / publish / ship / 发版 / 上线 / 打 tag）或明确要求生成 Release 产物时使用本技能。

## 前置条件

1. **工作区干净**：脚本第一行即 `git status --porcelain` 检查，若有未提交改动会直接退出。
2. **GitHub 或 Gitee Token**：三级 fallback，优先级从高到低 ——
   - 当前 PowerShell 会话环境变量 `$env:GITHUB_TOKEN` / `$env:GITEE_TOKEN`
   - 仓库级配置 `scripts/.release.env`（KEY=VALUE 格式，已在 `.gitignore`）
   - 用户级配置 `~/.adb-tools/release.env`（跨项目共享）
   - GitHub scope：`repo` 或 `public_repo`；Gitee scope：`projects` + `user_info`。
   - 脚本根据 `git remote get-url origin` 自动识别平台（`github.com` / `gitee.com`）。
3. **本机有 VS C++ 工具链**：`flutter doctor` 中 `Visual Studio - develop Windows apps` 为勾号。

## 参数

| 参数 | 说明 |
|------|------|
| `-Version X.Y.Z` | 版本号。不传则从 `pubspec.yaml` 的 `version:` 字段读取（自动去掉 `+build` 后缀） |
| `-Note "..."` | Release 说明，支持 Markdown。不传则用默认 `Release vX.Y.Z` |
| `-DryRun` | 只构建 + 打包 + 打**本地** tag，**不推送、不上传**。发布前务必先跑一次 |
| `-SkipBuild` | 跳过 `flutter build`，复用现有 `build/windows/x64/runner/Release` 目录重新打包/tag/upload |

Tag 固定为 `v<Version>`（带 v 前缀）。

## 标准发布流程

```powershell
# 1. 设置 token（任选其一）
#    A. 会话环境变量
$env:GITHUB_TOKEN = "ghp_xxx"
#    B. 写入 scripts/.release.env 或 ~/.adb-tools/release.env
#       （格式：KEY=VALUE，支持 # 注释、单/双引号包裹值）

# 2. 先 DryRun 确认没问题（产物、sha256、tag message）
.\scripts\release.ps1 -DryRun -Version 0.2.0 -Note "Release v0.2.0"

# 3. 满意后正式发布
.\scripts\release.ps1 -Version 0.2.0 -Note "Release v0.2.0"
```

正式发布脚本自动做的事：

1. `flutter build windows --release`（除非 `-SkipBuild`）
2. `Compress-Archive build/windows/x64/runner/Release/* → dist/adb-tools-windows-0.2.0.zip`
3. 输出 sha256（记录在 tag message 里）
4. `git tag -a v0.2.0 -m "..."`
5. `git push origin v0.2.0`
6. 调 REST API 创建 Release 并上传 zip

## 典型变体

```powershell
# 复用已构建好的产物
.\scripts\release.ps1 -SkipBuild -Version 0.2.0

# 显式跳过构建 + 只跑 DryRun
.\scripts\release.ps1 -SkipBuild -DryRun
```

## 常见陷阱

| 问题 | 处理 |
|------|------|
| `Dirty worktree - commit or stash first` | 把当前改动提交或 `git stash` 后再跑 |
| `Tag vX.Y.Z already exists` | 本地 tag 已存在，先 `git tag -d vX.Y.Z` 删除旧 tag（如果已 push 过则用 `-f` 强推） |
| `flutter build failed` | 通常是 C++ 工具链缺失，跑 `flutter doctor` 确认 |
| `Unknown origin URL: ...` | 脚本只识别 github.com / gitee.com，把 origin 设成这两种之一 |
| `Missing GITHUB_TOKEN / GITEE_TOKEN` | 三级 fallback 都没找到，重新 `$env:GITHUB_TOKEN = "..."` 或写入 `scripts/.release.env` / `~/.adb-tools/release.env` |
| 上一个 DryRun 的 tag 没删 | `git tag -d v0.2.0` 删掉 |
| 构建产物是旧 VS 路径 | 删掉 `build/windows` 目录让 CMake 重新生成 |

## 产物位置

- Release exe 目录：`build/windows/x64/runner/Release/`
- Zip 包：`dist/adb-tools-windows-<version>.zip`（DryRun 后记得清掉，脚本不会自动删）

## 编码

脚本本身用纯 ASCII 编写，避免 PowerShell 5 在非 UTF-8 环境下解析中文字符串出错。运行时输出也是英文，tag message 里的 release note 部分可以包含中文（由用户传入）。