import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/adb_env.dart';
import '../providers/app_provider.dart';
import 'adb_utils.dart';
import 'prefs_key.dart';

/// `adb version` 输出里能拿到的三项信息；格式不对时对应项为 null。
typedef AdbVersionInfo = ({
  String? version,
  String? buildVersion,
  String? installedAs,
});

/// 解析 `adb version` 的输出。
///
/// ```
/// Android Debug Bridge version 1.0.41
/// Version 36.0.2-13899861
/// Installed as C:\...\adb.exe
/// ```
///
/// [AdbVersionInfo] 里 `version` 是协议版本（1.0.41），
/// `buildVersion` 才是 platform-tools 版本（36.0.2-13899861）。
AdbVersionInfo parseAdbVersionOutput(String text) {
  final version = RegExp(r'Android Debug Bridge version\s+([\w.\-]+)')
      .firstMatch(text)
      ?.group(1);
  final buildVersion = RegExp(r'^Version\s+([\w.\-]+)', multiLine: true)
      .firstMatch(text)
      ?.group(1);
  final installedAs = RegExp(r'^Installed as\s+(.+)$', multiLine: true)
      .firstMatch(text)
      ?.group(1)
      ?.trim();
  return (
    version: version,
    buildVersion: buildVersion,
    installedAs: installedAs,
  );
}

/// ADB 环境：当前用哪个 adb client、机器上有哪些 adb、5037 上的 server 是多少版。
///
/// 三件事分开看：
/// - **执行**：所有 adb 命令最终走 [ADBUtils.exec]，那里的可执行文件由 [exePath] 决定，
///   而 [exePath] 就是 [resolvedPath]（手动指定 → PATH 顺序 → 随包内置），
///   投屏用的 scrcpy 也从 [scrcpyEnv] 拿到同一个路径，全应用只有这一处解析。
/// - **检测**：只读文件系统 + 每条候选跑一次 `adb version`，不启动、不重启 server。
/// - **server**：用 smart-socket 的 `host:version` 直接问 5037，不依赖任何 client，
///   所以即使当前 adb 起不来也能看到运行中的 server 版本。
class AdbEnv {
  AdbEnv._();

  /// adb server 固定监听的回环端口
  static const int adbServerPort = 5037;

  /// 单个候选 `adb version` 的超时。正常几十毫秒，3 秒说明这个 exe 有问题
  static const Duration versionTimeout = Duration(seconds: 3);

  /// 连接 5037 的超时。端口没监听时会立刻被拒，这里是兜底
  static const Duration connectTimeout = Duration(milliseconds: 400);

  /// 用户手动指定的 adb 绝对路径；null 表示自动（PATH）
  static String? _pinnedPath;

  /// [resolvedPath] 的缓存；`_resolvedCached` 为 false 时重新解析
  static String? _resolvedPath;
  static bool _resolvedCached = false;

  /// prefs 读取只做一次，供 [load] / [ensureLoaded] 共享
  static Future<void>? _loading;

  static String? get pinnedPath => _pinnedPath;

  static bool get isPinned => (_pinnedPath ?? '').isNotEmpty;

  /// 本应用解析到的 adb 绝对路径：手动指定 → PATH 顺序里第一个存在的 adb
  /// → 随包内置的 adb。都找不到返回 null。
  ///
  /// 「用哪个 adb」只有这一个来源：执行命令（[exePath]）和投屏（[scrcpyEnv]）
  /// 都取它，不再各自解析一遍，否则自动模式下应用和 scrcpy 会各找一个。
  ///
  /// `workDir` 还没就绪时（`SteupUtils.init()` 尚未跑完）不写缓存，免得把
  /// 「只有 PATH、没算内置」的结果钉死。
  static String? get resolvedPath {
    if (_resolvedCached) return _resolvedPath;
    final resolved = _resolveClient();
    if (isPinned || (workDir ?? '').isNotEmpty) {
      _resolvedPath = resolved;
      _resolvedCached = true;
    }
    return resolved;
  }

  static String? _resolveClient() {
    if (isPinned && _isFile(_pinnedPath!)) return _pinnedPath;

    for (final dir in _pathDirs()) {
      final exe = '$dir${Platform.pathSeparator}$adbFileName';
      if (_isFile(exe)) return exe;
    }

    final bundled = bundledAdbPath;
    if (bundled.isNotEmpty && _isFile(bundled)) return bundled;

    return null;
  }

  /// 选择变了就作废缓存，下一次读 [resolvedPath] 重新解析
  static void _invalidateResolved() {
    _resolvedPath = null;
    _resolvedCached = false;
  }

  /// 界面展示用的说法
  static String get label => isPinned ? _pinnedPath! : '自动（PATH 中的 adb）';

  /// 所有 adb 命令实际执行的可执行文件。
  ///
  /// 解析不到时退回裸名 `adb`（交给系统按 PATH 搜），与历史行为一致。
  static String get exePath => resolvedPath ?? 'adb';

  /// 交给 scrcpy 的 `ADB` 环境变量。
  ///
  /// 恒为本应用解析到的那个 adb（绝对路径），投屏和面板、命令因此跑同一个
  /// client，不会出现「投屏能连、面板连不上」这种两个 client 版本不一致的
  /// 怪现象。只有完全解析不到时才不设，退回 scrcpy 自己按 PATH 找。
  static Map<String, String>? get scrcpyEnv {
    final resolved = resolvedPath;
    return resolved == null ? null : {'ADB': resolved};
  }

  static String get adbFileName => Platform.isWindows ? 'adb.exe' : 'adb';

  /// 应用随包分发的 adb（`<app>\data\flutter_assets\assets\exec\win\adb.exe`）
  static String get bundledAdbPath {
    final dir = workDir;
    if (dir == null || dir.isEmpty) return '';
    return '$dir${Platform.pathSeparator}$adbFileName';
  }

  // ---------------------------------------------------------------------------
  // 当前选择
  // ---------------------------------------------------------------------------

  /// 启动时读回上次的选择。文件已经不在了（卸载 / 移动）就静默回落到自动，
  /// 否则每次执行命令都会报「无法启动 adb」。
  ///
  /// 只真正读一次：启动流程里 `SteupUtils.init()` 是异步调用的，
  /// 第一条 adb 命令有可能抢在它前面，[ensureLoaded] 会等同一次读盘。
  static Future<void> load() => _loading ??= _readPinnedPath();

  /// 保证选择已经从 prefs 读回来（[ADBUtils.exec] 执行前会先等它）
  static Future<void> ensureLoaded() => load();

  static Future<void> _readPinnedPath() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = (prefs.getString(PKEY_ADB_PATH) ?? '').trim();
    _invalidateResolved();
    if (saved.isEmpty) {
      _pinnedPath = null;
      return;
    }
    if (_isFile(saved)) {
      _pinnedPath = saved;
      return;
    }
    _pinnedPath = null;
    await prefs.remove(PKEY_ADB_PATH);
    debugPrint('AdbEnv: 已保存的 adb 路径不存在，回落到自动 —— $saved');
  }

  /// 指定要用的 adb；传 null / 空串表示回到自动。
  ///
  /// 返回 false 表示路径不是可用的文件，调用方应该提示用户而不是静默改状态。
  static Future<bool> pin(String? path) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = (path ?? '').trim();
    _invalidateResolved();
    if (trimmed.isEmpty) {
      _pinnedPath = null;
      await prefs.remove(PKEY_ADB_PATH);
      return true;
    }

    final absolute = _absolute(trimmed);
    if (!_isFile(absolute)) return false;

    _pinnedPath = absolute;
    await prefs.setString(PKEY_ADB_PATH, absolute);
    return true;
  }

  /// 手动添加过的 adb 路径
  static Future<List<String>> extraPaths() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(PKEY_ADB_EXTRA_PATHS) ?? const <String>[];
  }

  static Future<void> addExtraPath(String path) async {
    final absolute = _absolute(path.trim());
    if (absolute.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(PKEY_ADB_EXTRA_PATHS) ?? <String>[];
    if (list.any((item) => item.toLowerCase() == absolute.toLowerCase())) {
      return;
    }
    list.add(absolute);
    await prefs.setStringList(PKEY_ADB_EXTRA_PATHS, list);
  }

  static Future<void> removeExtraPath(String path) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(PKEY_ADB_EXTRA_PATHS) ?? <String>[];
    list.removeWhere((item) => item.toLowerCase() == path.toLowerCase());
    await prefs.setStringList(PKEY_ADB_EXTRA_PATHS, list);

    // 正在用的那条被移除，回落到自动
    if (isPinned && _pinnedPath!.toLowerCase() == path.toLowerCase()) {
      await pin(null);
    }
  }

  // ---------------------------------------------------------------------------
  // 检测
  // ---------------------------------------------------------------------------

  /// 扫一遍环境：PATH 中的 adb + 内置 adb + 手动添加的，逐个探测版本，
  /// 再读一次运行中的 server 状态。
  static Future<AdbEnvReport> scan() async {
    final candidates = await _collectCandidates();
    // 并发探测：每个候选只跑一次 `adb version`，串行会白白拖慢面板打开
    await Future.wait(candidates.where((c) => c.exists).map(_probe));

    return AdbEnvReport(
      candidates: candidates,
      server: await serverStatus(known: candidates),
      pinnedPath: _pinnedPath,
      scannedAt: DateTime.now(),
    );
  }

  static Future<List<AdbCandidate>> _collectCandidates() async {
    final result = <AdbCandidate>[];
    final seen = <String, AdbCandidate>{};

    /// 同一个文件只收一条；先出现的（PATH 里更靠前的）保留 pathIndex
    AdbCandidate? add(String exe, AdbSource source, {int? pathIndex}) {
      if (!_isFile(exe)) return null;
      final key = _normalize(exe);
      final existing = seen[key];
      if (existing != null) return existing;
      final candidate = AdbCandidate(
        path: exe,
        source: source,
        pathIndex: pathIndex,
      );
      seen[key] = candidate;
      result.add(candidate);
      return candidate;
    }

    final dirs = _pathDirs();
    for (var i = 0; i < dirs.length; i++) {
      add(
        '${dirs[i]}${Platform.pathSeparator}$adbFileName',
        AdbSource.path,
        pathIndex: i + 1,
      );
    }

    final bundled = bundledAdbPath;
    if (bundled.isNotEmpty) {
      final hit = add(bundled, AdbSource.bundled);
      if (hit != null) hit.isBundled = true;
    }

    for (final extra in await extraPaths()) {
      final candidate = add(extra, AdbSource.manual);
      if (candidate != null) {
        if (_isSamePath(candidate.path, bundled)) candidate.isBundled = true;
        continue;
      }
      // 文件已经被删掉：照样列出来，用户能看出自己加过什么、为什么不可选
      final key = _normalize(extra);
      if (seen.containsKey(key)) continue;
      final missing = AdbCandidate(path: extra, source: AdbSource.manual)
        ..exists = false
        ..error = '文件不存在';
      seen[key] = missing;
      result.add(missing);
    }

    return result;
  }

  /// PATH 里的目录，按实际生效顺序去重。
  ///
  /// 会去掉首尾引号、展开 `%VAR%`；相对路径不参与检测（系统解析它要靠当前目录，
  /// 检测阶段不猜，免得列出「看起来有、实际用不到」的一条）。
  static List<String> _pathDirs() {
    final raw = Platform.environment['PATH'] ?? Platform.environment['Path'];
    if (raw == null || raw.isEmpty) return const <String>[];

    final separator = Platform.isWindows ? ';' : ':';
    final seen = <String>{};
    final dirs = <String>[];

    for (var part in raw.split(separator)) {
      var dir = part.trim();
      if (dir.isEmpty) continue;
      if (dir.length >= 2 && dir.startsWith('"') && dir.endsWith('"')) {
        dir = dir.substring(1, dir.length - 1).trim();
      }
      dir = _expandVars(dir);
      if (dir.isEmpty || !_isAbsolute(dir)) continue;
      if (!seen.add(_normalizeDir(dir))) continue;
      dirs.add(dir);
    }
    return dirs;
  }

  static final RegExp _winVarPattern = RegExp(r'%([^%]+)%');

  static String _expandVars(String value) {
    if (!Platform.isWindows) return value;
    return value.replaceAllMapped(_winVarPattern, (match) {
      final name = match.group(1)!;
      return Platform.environment[name] ?? match.group(0)!;
    });
  }

  /// 探测一条候选的版本号（`adb version`，不启动 server）
  static Future<void> _probe(AdbCandidate candidate) async {
    final result = await _runVersion(candidate.path);
    if (result == null) {
      candidate.error = '执行超时（${versionTimeout.inSeconds}s）';
      return;
    }

    final text = '${result.stdout}\n${result.stderr}';
    final parsed = parseAdbVersionOutput(text);
    final version = parsed.version;
    if (version == null || version.isEmpty) {
      final first = text
          .split('\n')
          .map((line) => line.trim())
          .firstWhere((line) => line.isNotEmpty, orElse: () => '');
      candidate.error =
          first.isEmpty ? '无法读取版本（退出码 ${result.exitCode}）' : first;
      return;
    }

    candidate.version = version;
    candidate.versionCode = int.tryParse(version.split('.').last);
    candidate.buildVersion = parsed.buildVersion;
    candidate.installedAs = parsed.installedAs;
    candidate.error = null;
  }

  /// 跑一次 `<exe> version`，超时就杀进程。
  ///
  /// 不走 [ADBUtils.runCmd]：那个会把命令写进右侧 Output 面板、而且用的是当前选中的
  /// client，检测别的候选时正好这两点都不想要。
  static Future<ProcessResult?> _runVersion(String exe) async {
    Process process;
    try {
      process = await Process.start(
        exe,
        const ['version'],
        workingDirectory: File(exe).parent.path,
        runInShell: false,
      );
    } catch (e) {
      return ProcessResult(0, -1, '', '无法执行：$e');
    }

    final output = StringBuffer();
    final error = StringBuffer();
    const decoder = Utf8Decoder(allowMalformed: true);
    final drains = <Future<void>>[
      process.stdout.transform(decoder).join().then(output.write),
      process.stderr.transform(decoder).join().then(error.write),
    ];

    int exitCode = -1;
    try {
      exitCode = await process.exitCode.timeout(versionTimeout);
    } on TimeoutException {
      try {
        process.kill();
      } catch (_) {
        // 进程可能已经自己退出了
      }
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        // 杀不掉就算了，检测结果按超时处理
      }
      try {
        await Future.wait(drains).timeout(const Duration(seconds: 2));
      } on TimeoutException {
        // 已收到的输出也不需要了
      }
      return null;
    }

    try {
      await Future.wait(drains).timeout(const Duration(seconds: 2));
    } on TimeoutException {
      // 进程退出后管道可能还没关，已收到的够解析了
    }

    return ProcessResult(0, exitCode, output.toString(), error.toString());
  }

  // ---------------------------------------------------------------------------
  // 运行中的 adb server
  // ---------------------------------------------------------------------------

  /// 读 5037 上的 server 状态。
  ///
  /// 端口没监听 → 未运行；监听但协议查询失败 → 运行中、版本未知。
  /// 全程只发一次 `host:version`，不会把 server 拉起来、也不会改它的状态。
  ///
  /// `host:version` 只回协议码（1.0.41），platform-tools 版本（36.0.2-…）
  /// 另按 [_resolveServerPlatformTools] 取；[known] 是本次已探测过的候选，
  /// 用来复用结果、避免多起进程。
  static Future<AdbServerStatus> serverStatus({
    List<AdbCandidate> known = const <AdbCandidate>[],
  }) async {
    Socket socket;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        adbServerPort,
        timeout: connectTimeout,
      );
    } catch (_) {
      return const AdbServerStatus(running: false);
    }

    int? versionCode;
    String? error;
    try {
      versionCode = await _queryHostVersion(socket);
    } catch (e) {
      error = '$e';
    } finally {
      try {
        socket.destroy();
      } catch (_) {
        // 已断开
      }
    }

    final process = await _detectServerProcess();
    final platformTools = await _resolveServerPlatformTools(
      exePath: process.exePath,
      serverVersionCode: versionCode,
      known: known,
    );

    return AdbServerStatus(
      running: true,
      versionCode: versionCode,
      pid: process.pid,
      exePath: process.exePath,
      error: versionCode == null ? (error ?? '协议查询无响应') : null,
      platformToolsVersion: platformTools.version,
      platformToolsSource: platformTools.source,
      platformToolsInferred: platformTools.inferred,
    );
  }

  /// 取运行中 server 的 platform-tools 版本，按可靠性从高到低：
  ///
  /// 1. server 进程的 exe 就是本次探测过的某个候选 → 直接复用它的版本号；
  /// 2. 否则对这条 exe 跑一次 `adb version`（只打印版本，不碰 server）；
  /// 3. 拿不到进程 exe 时，按协议码相同的候选推测（标记 `inferred`）。
  ///
  /// 都失败返回空，界面显示「未知」，不编造版本号。
  static Future<({String? version, String? source, bool inferred})>
      _resolveServerPlatformTools({
    required String? exePath,
    required int? serverVersionCode,
    required List<AdbCandidate> known,
  }) async {
    if (exePath != null && exePath.isNotEmpty) {
      for (final candidate in known) {
        final build = candidate.buildVersion;
        if (!candidate.exists || build == null || build.isEmpty) continue;
        if (_isSamePath(candidate.path, exePath)) {
          return (version: build, source: exePath, inferred: false);
        }
      }

      final result = await _runVersion(exePath);
      if (result != null) {
        final build =
            parseAdbVersionOutput('${result.stdout}\n${result.stderr}')
                .buildVersion;
        if (build != null && build.isNotEmpty) {
          return (version: build, source: exePath, inferred: false);
        }
      }
    }

    if (serverVersionCode != null) {
      for (final candidate in known) {
        final build = candidate.buildVersion;
        if (!candidate.exists || build == null || build.isEmpty) continue;
        if (candidate.versionCode == serverVersionCode) {
          return (version: build, source: candidate.path, inferred: true);
        }
      }
    }

    return (version: null, source: null, inferred: false);
  }

  /// smart-socket：`000Chost:version` → `OKAY` + 4 位十六进制长度 + 十六进制版本号
  static Future<int?> _queryHostVersion(Socket socket) async {
    final completer = Completer<int?>();
    final bytes = <int>[];
    late StreamSubscription<List<int>> subscription;

    subscription = socket.listen(
      (data) {
        bytes.addAll(data);
        try {
          final parsed = _parseHostResponse(bytes);
          if (parsed.done && !completer.isCompleted) {
            completer.complete(parsed.versionCode);
          }
        } catch (e) {
          if (!completer.isCompleted) completer.completeError(e);
        }
      },
      onError: (Object e) {
        if (!completer.isCompleted) completer.completeError(e);
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete(null);
      },
      cancelOnError: true,
    );

    try {
      socket.add(ascii.encode('000Chost:version'));
      await socket.flush();
      return await completer.future
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
    } finally {
      await subscription.cancel();
    }
  }

  /// 解析 smart-socket 响应；数据还没收全时返回 `done: false`。
  static ({bool done, int? versionCode}) _parseHostResponse(List<int> bytes) {
    if (bytes.length < 4) return (done: false, versionCode: null);

    final status = ascii.decode(bytes.sublist(0, 4), allowInvalid: true);
    if (status != 'OKAY' && status != 'FAIL') {
      throw const FormatException('不是 adb server 的响应');
    }
    if (bytes.length < 8) return (done: false, versionCode: null);

    final lengthHex = ascii.decode(bytes.sublist(4, 8), allowInvalid: true);
    final length = int.tryParse(lengthHex, radix: 16);
    if (length == null) throw const FormatException('响应长度非法');
    if (bytes.length < 8 + length) return (done: false, versionCode: null);

    final payload =
        ascii.decode(bytes.sublist(8, 8 + length), allowInvalid: true);
    if (status == 'FAIL') throw FormatException('server 拒绝查询：$payload');

    return (done: true, versionCode: int.tryParse(payload.trim(), radix: 16));
  }

  /// 找到持有 5037 的进程和它的 exe（仅 Windows，best-effort）。
  ///
  /// 失败一律返回空，界面上就是「来源未知」，不影响版本号等其它信息。
  static Future<({int? pid, String? exePath})> _detectServerProcess() async {
    if (!Platform.isWindows) return (pid: null, exePath: null);

    const script = r'''
$conn = Get-NetTCPConnection -State Listen -LocalPort 5037 -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $conn) { exit 0 }
$processId = $conn.OwningProcess
$exe = ''
try { $exe = (Get-Process -Id $processId -ErrorAction Stop).Path } catch { $exe = '' }
"$processId|$exe"
''';

    try {
      final result = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', script],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 3));

      final line = '${result.stdout}'
          .trim()
          .split('\n')
          .map((item) => item.trim())
          .firstWhere((item) => item.isNotEmpty, orElse: () => '');
      if (line.isEmpty) return (pid: null, exePath: null);

      final parts = line.split('|');
      final pid = int.tryParse(parts.first.trim());
      final exe = parts.length > 1 ? parts[1].trim() : '';
      return (pid: pid, exePath: exe.isEmpty ? null : exe);
    } catch (e) {
      debugPrint('AdbEnv: 探测 adb server 进程失败 -> $e');
      return (pid: null, exePath: null);
    }
  }

  /// 用当前所选 client 重启 adb server（kill → start）。
  ///
  /// 只在用户显式点击时调用：它会打断正在跑的 install / push / scrcpy。
  static Future<bool> restartServer() async {
    await ADBUtils.runCmd(
      const ['kill-server'],
      timeout: const Duration(seconds: 15),
    );
    final result = await ADBUtils.runCmd(
      const ['start-server'],
      timeout: const Duration(seconds: 20),
    );

    final text = '${result.output}\n${result.error}'.toLowerCase();
    return result.exitCode == 0 && !text.contains('error');
  }

  // ---------------------------------------------------------------------------
  // 路径工具
  // ---------------------------------------------------------------------------

  static bool _isFile(String path) {
    if (path.isEmpty) return false;
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  static String _absolute(String path) {
    if (path.isEmpty) return '';
    return File(path).absolute.path;
  }

  /// 归一化到「同一个文件」的键：Windows 不区分大小写，符号链接解开后比较
  static String _normalize(String path) {
    var normalized = _absolute(path);
    if (Platform.isWindows) {
      try {
        normalized = File(normalized).resolveSymbolicLinksSync();
      } catch (_) {
        // 文件不存在时解不了，用绝对路径比较
      }
      return normalized.toLowerCase();
    }
    return normalized;
  }

  static String _normalizeDir(String dir) {
    var normalized = dir;
    if (Platform.isWindows) normalized = normalized.replaceAll('/', r'\');
    while (normalized.length > 1 &&
        (normalized.endsWith(r'\') || normalized.endsWith('/'))) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  static bool _isSamePath(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    return _normalize(a) == _normalize(b);
  }

  static bool _isAbsolute(String path) {
    if (Platform.isWindows) {
      return RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(path) ||
          path.startsWith(r'\\');
    }
    return path.startsWith('/');
  }
}
