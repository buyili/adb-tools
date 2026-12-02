import 'dart:convert';
import 'dart:io';

/// GitHub / Gitee Release 版本检查。
///
/// 零额外依赖，用 dart:io HttpClient 调 REST API。
class UpdateChecker {
  UpdateChecker._();

  /// 默认仓库（和 release.ps1 一致）。
  static const String _owner = 'buyili';
  static const String _repo = 'adb-tools';

  /// 远端最新 release 信息。
  static Future<RemoteRelease?> fetchLatest({
    String owner = _owner,
    String repo = _repo,
  }) async {
    // 先试 GitHub，失败试 Gitee。
    final candidates = [
      _ApiEndpoint(
        url: Uri.parse('https://api.github.com/repos/$owner/$repo/releases/latest'),
        webUrl: 'https://github.com/$owner/$repo/releases',
      ),
      _ApiEndpoint(
        url: Uri.parse('https://gitee.com/api/v5/repos/$owner/$repo/releases/latest'),
        webUrl: 'https://gitee.com/$owner/$repo/releases',
      ),
    ];
    for (final ep in candidates) {
      try {
        final result = await _getJson(ep.url);
        final tag = (result['tag_name'] as String?) ?? '';
        if (tag.isEmpty) continue;
        final url = (result['html_url'] as String?) ?? ep.webUrl;
        return RemoteRelease(tag: tag, url: url);
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// 比较版本号。
  /// 返回正数：remote 更新；0：相同；负数：local 更新（或相同）。
  /// 支持 "v" 前缀、semver 和 build number（如 0.2.0 / 0.2.0+1 / v0.2.0+42）。
  static int compare(String local, String remote) {
    final a = _parse(local);
    final b = _parse(remote);
    for (var i = 0; i < 3; i++) {
      final cmp = (a[i] ?? 0).compareTo(b[i] ?? 0);
      if (cmp != 0) return cmp;
    }
    // build number（+ 后面的部分）作为第四段比较
    final buildA = a[3] ?? 0;
    final buildB = b[3] ?? 0;
    return buildA.compareTo(buildB);
  }

  static List<int?> _parse(String v) {
    var s = v.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    int? buildNum;
    final plusIdx = s.indexOf('+');
    if (plusIdx > 0) {
      buildNum = int.tryParse(s.substring(plusIdx + 1));
      s = s.substring(0, plusIdx);
    }
    final parts = s.split('.');
    return [
      int.tryParse(parts.isNotEmpty ? parts[0] : ''),
      int.tryParse(parts.length > 1 ? parts[1] : ''),
      int.tryParse(parts.length > 2 ? parts[2] : ''),
      buildNum,
    ];
  }

  static Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'adb-tools-update-checker');
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw HttpException(
          '${resp.statusCode} ${resp.reasonPhrase}',
          uri: uri,
        );
      }
      final body = await resp.transform(utf8.decoder).join();
      return jsonDecode(body) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }
}

/// 远端 release 信息。
class RemoteRelease {
  final String tag; // 如 "v0.2.0"
  final String url; // releases 页面
  const RemoteRelease({required this.tag, required this.url});
}

class _ApiEndpoint {
  final Uri url;
  final String webUrl;
  const _ApiEndpoint({required this.url, required this.webUrl});
}
