# aShellYou 自动补全数据源（Flutter 移植包）

从 [DP-Hridayan/aShellYou](https://github.com/DP-Hridayan/aShellYou)（commit `2e61aa0`）提取的输入补全数据，可直接放进 Flutter 项目使用。

## 文件清单

| 文件 | 用途 | 放到 Flutter 项目的 |
|---|---|---|
| `ashell_autocomplete_data.json` | 全部静态数据（202 条命令、59 个权限、20 条 adb 命令） | `assets/ashell_autocomplete_data.json` |
| `ashell_autocomplete.dart` | 数据模型 + 加载 + 输入类型识别 + 候选过滤 | `lib/ashell_autocomplete.dart` |
| `ashell_autocomplete_test.dart` | 与 Kotlin 原测试对应的行为校验 | `test/ashell_autocomplete_test.dart` |
| `extract_ashell_data.py` | 上游仓库更新后重新生成 JSON | 项目根目录（可选） |

## 数据来源对应关系

原仓库的补全逻辑在 `ShellViewModel` 的 `suggestions` 流里，四类候选来自四处：

| 类型 | 原仓库位置 | 本包中的字段 |
|---|---|---|
| 普通命令 | `feature/commandexamples/.../source/PreloadedCommands.kt`（Room `command_database` 的预置数据） | `commands[]` |
| 包名 | 设备实时读取（PackageManager / Shizuku） | 运行时由调用方传入 `packages` |
| 权限 | `feature/shell/.../permission/PermissionProvider.kt` | `adbPermissions[]` |
| `adb` 子命令 | `feature/shell/.../wifi_adb_shell/domain/model/AdbCommandCatalog.kt` | `adbCommands[]` |

包名依赖设备状态，无法静态提取，所以保留为运行时参数。

## JSON 结构

```json
{
  "schemaVersion": 1,
  "source": { "repo": "...", "commit": "2e61aa0", "files": { ... } },
  "counts": { "commands": 202, "adbPermissions": 59, "adbCommands": 20 },
  "adbCommands": ["adb devices", "adb devices -l", "..."],
  "adbPermissions": ["android.permission.ACCESS_FINE_LOCATION", "..."],
  "commands": [
    {
      "command": "am broadcast -a <action>",
      "description": "Sends a broadcast intent with the specified action.",
      "labels": ["intent", "broadcast", "system"]
    }
  ]
}
```

`labels` 共 111 个标签（`package`、`file`、`permission`、`reboot` 等），可直接做分类筛选或搜索加权。

## 接入步骤

1. 拷贝两个文件到对应目录，`pubspec.yaml` 注册资源：

```yaml
flutter:
  assets:
    - assets/ashell_autocomplete_data.json
```

2. 启动时加载一次（约 43 KB，可缓存复用）：

```dart
final ShellAutocompleteData data = await ShellAutocompleteData.load();
```

3. 输入变化时取候选，建议加 150–300 ms 防抖：

```dart
final ShellInputContext ctx = detectSuggestionContext(controller.text);
final List<ShellSuggestion> suggestions = data.suggest(
  ctx,
  packages: installedPackages, // 从你项目的设备侧获取
);
```

4. 选中后插入：命令类替换整个输入框（`ctx.filterPrefix` 是整行），包名/权限类替换当前 token（`ctx.currentToken`）——与 Kotlin 版 `applySuggestion` 的行为一致。

## 匹配规则（与源实现保持一致）

| 类型 | 匹配方式 | 上限 | 说明 |
|---|---|---|---|
| 命令 | `contains`，忽略大小写 | 不限 | 输入为空不返回候选 |
| 包名 | `startsWith`，忽略大小写 | 50 | 需传入已安装包名 |
| 权限 | `startsWith`，忽略大小写 | 50 | — |
| adb | `startsWith`，忽略大小写 | 不限 | 排除与输入完全相同的一项 |

输入类型识别规则也按原逻辑移植：先判断 `adb` 前缀 → `adb shell` / `adb exec-out` 之后继续按普通命令递归判断 → 含点号的 token 再分 `android.*`（权限）与其它（包名）。`adb connect 192.168.1.5` 里的 IP 不会被误判成包名。

## 两点注意

- 原仓库还有一个 `AutocompleteUseCase`（调 LLM 续写命令），但仓库内没有调用点，本包未包含，也没有引入任何网络依赖。
- 原项目用 Room 存命令，支持用户自增命令、收藏、使用次数排序。本包只是静态基线数据；如果 Flutter 端也要这套能力，建议用 `sqflite`/`drift` 建同样的表，把 `commands[]` 作为首次建库的种子数据，字段映射为 `command`、`description`、`labels`，再补 `isFavourite`、`useCount`。

## 更新数据

上游改动后重新生成：

```bash
git clone --depth 1 https://github.com/DP-Hridayan/aShellYou.git
python3 extract_ashell_data.py --repo ./aShellYou --out ashell_autocomplete_data.json
```

脚本按 `CommandEntity(...)` 分块解析，已处理 description 用 `+` 拼接两段字符串的情况；目前 202 条全部解析成功，无重复命令。

> （注：部分内容由豆包 AI 生成）