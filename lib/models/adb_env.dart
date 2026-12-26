/// ADB 环境检测的结果模型。
///
/// 一个 [AdbCandidate] 是「机器上能被当成 adb client 用」的一个可执行文件：
/// PATH 里命中的、应用自带的内置 adb、用户手动添加的。每次打开检测面板都会
/// 重新扫一遍并重新探测版本，所以这些字段是可变的聚合对象。
enum AdbSource {
  /// 系统 PATH 中命中
  path,

  /// 应用随包分发的内置 adb（data/flutter_assets/assets/exec/win/adb.exe）
  bundled,

  /// 用户手动添加的路径（保存在 prefs，重启后仍参与检测）
  manual,
}

class AdbCandidate {
  AdbCandidate({
    required this.path,
    required this.source,
    this.pathIndex,
  });

  /// adb 可执行文件的绝对路径
  final String path;

  final AdbSource source;

  /// 在 PATH 中的位置，从 1 开始；不在 PATH 里时为 null
  final int? pathIndex;

  /// 和内置 adb 是否同一个文件（PATH 里放的就是应用自带的那个）
  bool isBundled = false;

  /// 文件当前是否还在。手动添加的路径被删掉后仍会列出来，只是不可选用
  bool exists = true;

  /// `Android Debug Bridge version 1.0.41` 里的 `1.0.41`
  String? version;

  /// `Version 35.0.2-12147458` 里的 `35.0.2-12147458`
  String? buildVersion;

  /// `Installed as …` 里的真实路径，能识别 PATH 里放的是转发脚本这类情况
  String? installedAs;

  /// client 版本码（1.0.41 → 41），用来和 server 版本比对
  int? versionCode;

  /// 探测失败（超时、无权限、文件损坏）时的原因
  String? error;

  bool get inPath => pathIndex != null;

  bool get versionKnown => version != null && version!.isNotEmpty;

  /// 低于 1.0.41 的 adb 没有 mDNS、也缺一些子命令，界面上给个提示
  bool get tooOld => versionCode != null && versionCode! < 41;

  /// 第一行版本号，界面上主显这个
  String get versionText => versionKnown ? version! : '版本未知';

  /// 第二行构建号，有就附上
  String get buildText => buildVersion ?? '';

  String get sourceLabel {
    if (source == AdbSource.manual) return isBundled ? '手动 · 内置' : '手动';
    if (source == AdbSource.bundled) return '内置';
    final idx = pathIndex;
    return isBundled ? '内置 · PATH #$idx' : 'PATH #$idx';
  }
}

/// `127.0.0.1:5037` 上那个 adb server 的状态。
///
/// 版本号来自 smart-socket 的 `host:version`，不依赖任何 client，
/// 所以就算当前 adb 起不来也能看到 server 是多少版。
class AdbServerStatus {
  const AdbServerStatus({
    this.running = false,
    this.versionCode,
    this.pid,
    this.exePath,
    this.error,
    this.platformToolsVersion,
    this.platformToolsSource,
    this.platformToolsInferred = false,
  });

  final bool running;

  /// server 版本码（41 → 即 1.0.41）
  final int? versionCode;

  /// 持有 5037 的进程 id（仅 Windows，探测失败为 null）
  final int? pid;

  /// 该进程的 exe 路径（仅 Windows，探测失败为 null）
  final String? exePath;

  /// 端口在监听但协议查询失败时的原因
  final String? error;

  /// server 二进制的 platform-tools 版本（`Version 36.0.2-13899861` 里的
  /// `36.0.2-13899861`）。`host:version` 只回协议码，这个必须另外问。
  final String? platformToolsVersion;

  /// [platformToolsVersion] 是从哪个 exe 探到的
  final String? platformToolsSource;

  /// 版本号是按「协议码相同的 client」推测的，而不是问 server 进程本身
  final bool platformToolsInferred;

  bool get versionKnown => versionCode != null;

  String get versionText => versionKnown ? '1.0.$versionCode' : '未知';

  String get stateText => running ? '运行中' : '未运行';

  bool get platformToolsKnown =>
      platformToolsVersion != null && platformToolsVersion!.isNotEmpty;

  String get platformToolsText =>
      platformToolsKnown ? platformToolsVersion! : '未知';
}

/// 一次完整检测的快照。
class AdbEnvReport {
  const AdbEnvReport({
    required this.candidates,
    required this.server,
    required this.pinnedPath,
    required this.scannedAt,
  });

  final List<AdbCandidate> candidates;
  final AdbServerStatus server;

  /// 用户手动指定的 adb 路径；null / 空表示「自动（PATH）」
  final String? pinnedPath;

  final DateTime scannedAt;

  int get pathCount => candidates.where((c) => c.inPath).length;

  /// 以 [pinned] 为当前选择时，实际会用来执行命令的 client。
  ///
  /// 指定了路径就用指定那条（文件没了则为 null），否则就是 PATH 里的第一条。
  /// 单独传选择而不是直接读 [pinnedPath]，是为了让面板在「刚切换、还没重新检测」
  /// 的那一刻也能立刻显示正确的结果，不用等一次完整扫描。
  AdbCandidate? clientFor(String? pinned) {
    if (pinned != null && pinned.isNotEmpty) {
      final target = pinned.toLowerCase();
      for (final c in candidates) {
        if (c.path.toLowerCase() == target) return c;
      }
      return null;
    }
    AdbCandidate? first;
    for (final c in candidates) {
      if (!c.inPath || !c.exists) continue;
      if (first == null ||
          (c.pathIndex ?? 1 << 30) < (first.pathIndex ?? 1 << 30)) {
        first = c;
      }
    }
    return first;
  }

  AdbCandidate? get effectiveClient => clientFor(pinnedPath);

  /// server 与当前 client 版本不一致。adb 下一条命令会自动 kill 掉旧 server，
  /// 界面提前告诉用户，避免误以为「连接突然全断了」。
  bool serverVersionMismatchFor(String? pinned) {
    final client = clientFor(pinned)?.versionCode;
    final serverCode = server.versionCode;
    if (client == null || serverCode == null) return false;
    return client != serverCode;
  }

  bool get serverVersionMismatch => serverVersionMismatchFor(pinnedPath);
}
