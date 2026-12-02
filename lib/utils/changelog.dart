/// 发布历史（Changelog）。
///
/// 按版本倒序排列，每条记录对应 GitHub Releases 上的一个 tag。
/// 修改后重新构建即可生效，无需额外依赖。
class ReleaseEntry {
  final String version; // 不含 'v' 前缀，如 "0.2.0"
  final DateTime date;
  final String summary; // 一句话概述
  final List<String> changes; // 具体改动要点

  ReleaseEntry({
    required this.version,
    required this.date,
    required this.summary,
    required this.changes,
  });
}

final List<ReleaseEntry> kReleaseHistory = [
  ReleaseEntry(
    version: '0.3.0',
    date: DateTime(2026, 12, 2),
    summary: '版本更新检查 + 发布历史',
    changes: [
      'feat: 关于对话框内嵌发布历史列表',
      'feat: 一键检查远端版本更新（GitHub/Gitee Release API）',
      'feat: VS Code tasks.json（Ctrl+Shift+B 直接跑 Windows 版）',
      'fix: release.ps1 大文件上传改 HttpClient + 422 已存在容错',
    ],
  ),
  ReleaseEntry(
    version: '0.2.0',
    date: DateTime(2026, 12, 2),
    summary: '主题适配 + 发布流水线',
    changes: [
      'fix: 浅色模式下标题栏按钮不可见（同步 window_manager 明暗）',
      'feat: 主题切换时同步更换窗口图标（light/dark 两套 ico）',
      'feat: 主界面右下角显示版本号，点击弹出关于对话框',
      'build: 新增 scripts/release.ps1，一键构建并发布到 GitHub/Gitee',
      'build: token 从 scripts/.release.env 或 ~/.adb-tools/release.env 读取',
    ],
  ),
  ReleaseEntry(
    version: '0.1.0',
    date: DateTime(2026, 11, 22),
    summary: '首个可用版本',
    changes: [
      'Windows 桌面端 ADB 工具箱基础功能',
      '设备列表、APK 安装、scrcpy 投屏',
      '浅/深/跟随系统 三种主题',
    ],
  ),
];
