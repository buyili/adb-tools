import 'dart:convert';
import 'dart:io';

/// 远端 Release 条目。
///
/// 从 GitHub / Gitee Releases API 拉取，替代原来硬编码的 kReleaseHistory。
class ReleaseEntry {
  final String tag; // 如 "v0.4.0"
  final String version; // 去掉 v 前缀和 build number，如 "0.4.0"
  final DateTime date;
  final String? body; // release note 原始 markdown
  final String url; // Release 详情页

  ReleaseEntry({
    required this.tag,
    required this.version,
    required this.date,
    required this.body,
    required this.url,
  });
}

/// 发布历史获取器（GitHub / Gitee Releases API）。
class ChangelogFetcher {
  ChangelogFetcher._();

  static const String _owner = 'buyili';
  static const String _repo = 'adb-tools';

  /// 拉取全部发布历史（按时间倒序）。
  ///
  /// 先试 GitHub，失败自动 fallback 到 Gitee。
  static Future<List<ReleaseEntry>?> fetchAll({
    String owner = _owner,
    String repo = _repo,
  }) async {
    final candidates = [
      _ApiSource(
        releasesUrl: Uri.parse('https://api.github.com/repos/$owner/$repo/releases'),
        webBase: 'https://github.com/$owner/$repo/releases',
      ),
      _ApiSource(
        releasesUrl: Uri.parse('https://gitee.com/api/v5/repos/$owner/$repo/releases'),
        webBase: 'https://gitee.com/$owner/$repo/releases',
      ),
    ];
    for (final src in candidates) {
      try {
        return await _fetchFrom(src);
      } catch (_) {
        continue;
      }
    }
    return null; // 全失败 → 调用方用 fallback
  }

  static Future<List<ReleaseEntry>> _fetchFrom(_ApiSource src) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(src.releasesUrl);
      req.headers.set(HttpHeaders.userAgentHeader, 'adb-tools-changelog');
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw HttpException(
          '${resp.statusCode} ${resp.reasonPhrase}',
          uri: src.releasesUrl,
        );
      }
      final body = await resp.transform(utf8.decoder).join();
      final list = jsonDecode(body) as List;
      final entries = <ReleaseEntry>[];
      for (final raw in list) {
        if (raw is! Map<String, dynamic>) continue;
        final tag = (raw['tag_name'] as String?) ?? '';
        if (tag.isEmpty) continue;
        final published = raw['published_at'] as String?;
        final date = published != null
            ? DateTime.tryParse(published) ?? DateTime.now()
            : DateTime.now();
        final bodyText = raw['body'] as String?;
        final url = (raw['html_url'] as String?) ?? src.webBase;
        // 去掉 tag 里的 'v' 前缀和 '+build' 后缀，便于 UI 显示
        var version = tag;
        if (version.startsWith('v') || version.startsWith('V')) {
          version = version.substring(1);
        }
        final plusIdx = version.indexOf('+');
        if (plusIdx > 0) version = version.substring(0, plusIdx);
        entries.add(ReleaseEntry(
          tag: tag,
          version: version,
          date: date,
          body: bodyText,
          url: url,
        ));
      }
      return entries;
    } finally {
      client.close();
    }
  }
}

class _ApiSource {
  final Uri releasesUrl;
  final String webBase;
  const _ApiSource({required this.releasesUrl, required this.webBase});
}

/// 离线兜底：网络失败时显示这三条（最后一次手动同步：v0.4.0）。
final List<ReleaseEntry> kFallbackReleaseHistory = [
  ReleaseEntry(
    tag: 'v0.4.0',
    version: '0.4.0',
    date: DateTime(2026, 12, 2),
    body: '**feat** 新增左下角退出按钮（带确认对话框）\n'
        '**feat** 版本号加 build number，UI 和更新检查同步支持\n'
        '**chore** 升级 window_manager 到 0.5.2\n'
        '**fix** release.ps1 flutter build 改用 Start-Process 绕过 NativeCommandError',
    url: 'https://github.com/buyili/adb-tools/releases/tag/v0.4.0',
  ),
  ReleaseEntry(
    tag: 'v0.3.0',
    version: '0.3.0',
    date: DateTime(2026, 12, 2),
    body: '**feat** 关于对话框内嵌发布历史列表\n'
        '**feat** 一键检查远端版本更新（GitHub/Gitee Release API）\n'
        '**feat** VS Code tasks.json（Ctrl+Shift+B 直接跑 Windows 版）\n'
        '**fix** release.ps1 大文件上传改 HttpClient + 422 已存在容错',
    url: 'https://github.com/buyili/adb-tools/releases/tag/v0.3.0',
  ),
  ReleaseEntry(
    tag: 'v0.2.0',
    version: '0.2.0',
    date: DateTime(2026, 12, 2),
    body: '**fix** 浅色模式下标题栏按钮不可见\n'
        '**feat** 主题切换时同步更换窗口图标\n'
        '**feat** 主界面右下角显示版本号\n'
        '**build** 新增 scripts/release.ps1 一键发布',
    url: 'https://github.com/buyili/adb-tools/releases/tag/v0.2.0',
  ),
];
