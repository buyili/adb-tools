#!/usr/bin/env python3
"""从 aShellYou 仓库重新提取补全数据源，生成 ashell_autocomplete_data.json。

用法：
    python3 extract_ashell_data.py --repo ./aShellYou --out ashell_autocomplete_data.json

仓库中三个来源文件：
    feature/commandexamples/.../data/local/source/PreloadedCommands.kt     命令示例（202 条）
    feature/shell/.../common/data/permission/PermissionProvider.kt         权限清单（59 条）
    feature/shell/.../wifi_adb_shell/domain/model/AdbCommandCatalog.kt     adb 命令（20 条）
"""

import argparse
import json
import re
import subprocess
from pathlib import Path

COMMANDS_PATH = "feature/commandexamples/src/main/java/in/hridayan/ashell/commandexamples/data/local/source/PreloadedCommands.kt"
PERMISSIONS_PATH = "feature/shell/src/main/java/in/hridayan/ashell/shell/common/data/permission/PermissionProvider.kt"
ADB_PATH = "feature/shell/src/main/java/in/hridayan/ashell/shell/wifi_adb_shell/domain/model/AdbCommandCatalog.kt"


def parse_commands(text: str) -> list[dict]:
    """按 CommandEntity(...) 分块解析。

    有的 description 是两段字符串用 + 拼接，因此把 description 区域内的引号片段全部拼起来。
    """
    items = []
    for block in text.split("CommandEntity(")[1:]:
        command = re.search(r'command\s*=\s*"([^"]*)"', block).group(1)
        labels_raw = re.search(r'labels\s*=\s*listOf\(([^)]*)\)', block).group(1)
        desc_region = block[block.index("description"):block.index("labels")]
        description = "".join(re.findall(r'"([^"]*)"', desc_region))
        labels = [x.strip().strip('"') for x in labels_raw.split(",") if x.strip()]
        items.append({"command": command, "description": description, "labels": labels})
    return items


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", default="aShellYou", help="aShellYou 仓库路径")
    ap.add_argument("--out", default="ashell_autocomplete_data.json")
    args = ap.parse_args()

    repo = Path(args.repo)
    commands = parse_commands((repo / COMMANDS_PATH).read_text(encoding="utf-8"))
    permissions = re.findall(
        r'"([^"]*android\.permission[^"]*)"',
        (repo / PERMISSIONS_PATH).read_text(encoding="utf-8"),
    )
    adb_commands = re.findall(
        r'"(adb[^"]*)"', (repo / ADB_PATH).read_text(encoding="utf-8")
    )

    try:
        commit = subprocess.check_output(
            ["git", "-C", str(repo), "rev-parse", "--short", "HEAD"], text=True
        ).strip()
    except subprocess.SubprocessError:
        commit = "unknown"

    payload = {
        "schemaVersion": 1,
        "source": {
            "repo": "https://github.com/DP-Hridayan/aShellYou",
            "commit": commit,
            "files": {
                "commands": COMMANDS_PATH,
                "adbPermissions": PERMISSIONS_PATH,
                "adbCommands": ADB_PATH,
            },
        },
        "counts": {
            "commands": len(commands),
            "adbPermissions": len(permissions),
            "adbCommands": len(adb_commands),
        },
        "adbCommands": adb_commands,
        "adbPermissions": permissions,
        "commands": commands,
    }

    Path(args.out).write_text(
        json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    print(f"已写出 {args.out}: {payload['counts']}")


if __name__ == "__main__":
    main()
#（注：内容由AI生成）
