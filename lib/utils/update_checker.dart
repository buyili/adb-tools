import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// GitHub Release 版本检查。
///
/// 两条通道，都不需要 token：
/// 1. REST API `/releases/latest`，额度按出口 IP 计（未认证每小时 60 次），
///    出口 IP 的额度被别处用完时会直接返回 403。
/// 2. 网页 `/releases/latest` 的 302 跳转，从 Location 里取 tag，
///    不吃 API 配额，所以 API 限流时仍能拿到版本。
class UpdateChecker {
  UpdateChecker._();

  /// 默认仓库（和 release.ps1 一致）。
  static const String _owner = 'buyili';
  static const String _repo = 'adb-tools';

  /// 单条通道的整体超时，避免「正在检查更新…」一直挂着。
  static const Duration _channelTimeout = Duration(seconds: 12);

  /// 检查远端最新 release。
  static Future<UpdateCheckResult> fetchLatest({
    String owner = _owner,
    String repo = _repo,
  }) async {
    final reasons = <String>[];

    // 通道 1：REST API。
    try {
      final json = await _getJson(
        Uri.parse('https://api.github.com/repos/$owner/$repo/releases/latest'),
      );
      final tag = (json['tag_name'] as String?) ?? '';
      if (tag.isNotEmpty) {
        return UpdateCheckResult.found(RemoteRelease(
          tag: tag,
          url: (json['html_url'] as String?) ?? _releasesPage(owner, repo),
        ));
      }
      reasons.add('GitHub API 未返回版本号');
    } catch (e) {
      reasons.add('GitHub API ${_describe(e)}');
    }

    // 通道 2：网页跳转（不占 API 配额）。
    try {
      final tag = await _latestTagFromRedirect(
        Uri.parse('https://github.com/$owner/$repo/releases/latest'),
      );
      return UpdateCheckResult.found(RemoteRelease(
        tag: tag,
        url: 'https://github.com/$owner/$repo/releases/tag/$tag',
      ));
    } catch (e) {
      reasons.add('Releases 页 ${_describe(e)}');
    }

    return UpdateCheckResult.failed(reasons.join('；'));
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

  static String _releasesPage(String owner, String repo) =>
      'https://github.com/$owner/$repo/releases';

  static HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = 'adb-tools-update-checker';

  static Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final client = _newClient();
    try {
      final body = await () async {
        final req = await client.getUrl(uri);
        final resp = await req.close();
        if (resp.statusCode != 200) {
          await resp.drain<void>();
          throw _HttpStatusError(resp.statusCode, resp.reasonPhrase, uri);
        }
        return resp.transform(utf8.decoder).join();
      }()
          .timeout(_channelTimeout);
      return jsonDecode(body) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
    }
  }

  /// 读 `/releases/latest` 的跳转取 tag。
  ///
  /// 302 的 Location 形如 `.../releases/tag/v0.11.0`；仓库没有 release 时是 404。
  static Future<String> _latestTagFromRedirect(Uri uri) async {
    final client = _newClient();
    try {
      final location = await () async {
        final req = await client.getUrl(uri);
        req.followRedirects = false;
        final resp = await req.close();
        final status = resp.statusCode;
        await resp.drain<void>();
        final loc = resp.headers.value(HttpHeaders.locationHeader);
        if (loc != null && status >= 300 && status < 400) return loc;
        throw _HttpStatusError(status, resp.reasonPhrase, uri);
      }()
          .timeout(_channelTimeout);

      final resolved = uri.resolve(location);
      final segments = resolved.pathSegments;
      final tagIdx = segments.indexOf('tag');
      if (tagIdx < 0 || tagIdx == segments.length - 1) {
        throw const FormatException('跳转地址里没有 tag');
      }
      return Uri.decodeComponent(segments[tagIdx + 1]);
    } finally {
      client.close(force: true);
    }
  }

  /// 把异常翻成给用户看的一句话，区分限流 / 不存在 / 网络不可达。
  static String _describe(Object e) {
    if (e is _HttpStatusError) {
      final code = e.code;
      if (code == 403 || code == 429) return '限流（$code），请稍后再试';
      if (code == 404) return '不存在（404）';
      return '请求失败（$code）';
    }
    if (e is TimeoutException) return '超时';
    if (e is SocketException) return '网络不可达';
    if (e is TlsException) return 'TLS 握手失败';
    if (e is FormatException) return '返回内容异常';
    return '请求失败（$e）';
  }
}

/// 检查结果：成功带 release，失败带用户可读的原因。
class UpdateCheckResult {
  final RemoteRelease? release;

  /// 失败原因（成功时为 null），多通道原因用「；」拼接。
  final String? error;

  const UpdateCheckResult.found(RemoteRelease this.release) : error = null;

  const UpdateCheckResult.failed(String this.error) : release = null;

  bool get isSuccess => release != null;
}

/// 远端 release 信息。
class RemoteRelease {
  final String tag; // 如 "v0.2.0"
  final String url; // releases 页面
  const RemoteRelease({required this.tag, required this.url});
}

/// 非 200 / 非 30x 的响应。
class _HttpStatusError implements Exception {
  final int code;
  final String? reason;
  final Uri uri;
  const _HttpStatusError(this.code, this.reason, this.uri);

  @override
  String toString() => '$code ${reason ?? ''} ($uri)';
}
