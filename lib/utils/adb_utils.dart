import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adb_tools/models/device.dart';
import 'package:adb_tools/models/mdns_service.dart';
import 'package:adb_tools/providers/app_provider.dart';
import 'package:adb_tools/providers/output_text_model.dart';
import 'package:cmd_plus/cmd_plus.dart';
import 'package:cross_file/cross_file.dart';

import '../models/cmd_task.dart';
import 'adb_env.dart';

typedef ArgsSerializeCallback = String Function(List<String> args);

/// 无线调试配对的结果
class PairOutcome {
  final bool success;

  /// 给用户看的结果说明（失败时是原因）
  final String message;

  /// 配对用的 host:port（配对端口，不能直接用来 connect）
  final String host;

  /// 配对输出 guid 里的手机序列号，如 `adb-bb0c022c-Pj0nX2` 中的 `bb0c022c`
  final String? deviceSerial;

  const PairOutcome({
    required this.success,
    required this.message,
    required this.host,
    this.deviceSerial,
  });
}

/// `adb mdns services` 的一次扫描结果。
///
/// [error] 非 null 表示命令本身没跑通（不支持 mDNS、超时、adb server 异常），
/// 和「跑通了但一台设备都没扫到」是两回事。
class MdnsScanResult {
  final List<MdnsService> services;
  final String? error;

  const MdnsScanResult({required this.services, this.error});

  bool get ok => error == null;
}

/// `adb devices -l` 的一次结果。
///
/// [ok] 为 false 表示命令本身没跑通（超时、server 异常），设备列表不可信，
/// 和「跑通了但一台设备都没有」是两回事。
class DeviceScanResult {
  final List<DeviceInfo> devices;
  final bool ok;
  final String error;

  const DeviceScanResult({
    required this.devices,
    required this.ok,
    this.error = '',
  });
}

class ADBUtils {
  /// 右侧 Output 面板里显示的 client 名。日志始终保持 `adb …` 的写法，
  /// 换过 adb 路径也不让每条命令都变成长路径；实际用的是哪个见 [AdbEnv]。
  static const cmd = 'adb';
  /// 默认超时。
  ///
  /// 之前每条命令都是无限期等待，一旦 adb server 卡住（比如手机拔线、
  /// dumpsys 输出过大把管道塞满），「执行中」的那条日志会永远转圈，
  /// 界面也拿不到结果。慢命令（install / push / dumpsys）在调用处单独放宽。
  static const Duration defaultTimeout = Duration(seconds: 120);

  /// 设备列表与信息补全的超时：`adb devices -l` 正常 0.1 秒，server 冷启动 2 秒左右，
  /// 6 秒足够判断「这回是真卡住了」，也不至于把 10 秒的刷新周期顶穿。
  static const Duration deviceTimeout = Duration(seconds: 6);

  /// 单台设备补信息（getprop 串几次）的超时。
  static const Duration enrichTimeout = Duration(seconds: 6);

  static Future<CmdPlusResult> runCmd(
    List<String> args, {
    ArgsSerializeCallback? argsSerialize,
    bool printOutput = true,
    Duration timeout = defaultTimeout,
    bool retryOnTransient = false,
  }) async {
    // get OutputTextModel instance.
    OutputTextNotifier notifier = OutputTextModelFactory.getIns();

    // serialize args
    String argsText =
        argsSerialize != null ? argsSerialize(args) : args.join(" ");
    late int taskIndex;
    if (printOutput) {
      taskIndex = notifier.addTask('$cmd $argsText');
    }

    var result = await exec(args, timeout: timeout);
    // 瞬时失败（server 没起来/起来了就死/握手读不到 OKAY）自动再跑一次，
    // 面板只在最后更新一次，不刷两行。
    if (retryOnTransient && isTransient('${result.output}\n${result.error}')) {
      await Future.delayed(const Duration(milliseconds: 300));
      result = await exec(args, timeout: timeout);
    }

    if (printOutput) {
      notifier.updateTask(taskIndex,
          '${result.error.isNotEmpty ? result.error : result.output}\n');
      final failed = result.exitCode != 0 ||
          _looksFailed('${result.output}\n${result.error}');
      notifier.updateTaskStatus(
          taskIndex, failed ? CmdTaskStatus.failure : CmdTaskStatus.success);
    }

    return result;
  }

  /// adb 的三类瞬时故障文案：server 没起来、起来了就死、握手读不到 `OKAY`。
  /// 出现这些字样时再跑一次往往就过了，不是命令本身有问题。
  static const List<String> transientSigns = [
    'could not read ok from adb server',
    'failed to start daemon',
    'cannot connect to daemon',
  ];

  static bool isTransient(String text) {
    final lower = text.toLowerCase();
    return transientSigns.any(lower.contains);
  }

  /// 真正执行 adb 的地方。
  ///
  /// 用 [Process.start] 而不是 `Process.run`：只有握着进程句柄，超时才杀得掉。
  /// stdout / stderr 用流式读取边读边等退出码，`adb shell dumpsys` 这类几十 MB
  /// 的输出不会把管道塞满（Windows 匿名管道缓冲只有 64 KB，塞满后父子互等，
  /// 表现为「命令必超时」）。
  ///
  /// **不要开 `runInShell`**：那会让 Windows 起一层 `cmd.exe` 再转给 adb，
  /// 超时时 `kill()` 只杀得掉 cmd.exe，真正的 adb.exe 变成孤儿继续抱着 5037 的连接，
  /// 于是每 10 秒的轮询就在后台堆一个退不出的 `adb devices -l`。
  ///
  /// 可执行文件由 [AdbEnv.exePath] 决定，也就是 [AdbEnv.resolvedPath]：手动指定
  /// 的那个、PATH 顺序里第一个 adb，或随包内置 adb。投屏的 scrcpy 也拿同一个路径，
  /// 两处不会指向两个 client。都解析不到才退回裸名 `adb`。绝对路径带空格也没问题，
  /// 参数是直接传给进程的，不经过任何 shell。
  static Future<CmdPlusResult> exec(
    List<String> args, {
    Duration timeout = defaultTimeout,
  }) async {
    Process process;
    // 启动时 prefs 里的 adb 选择是异步读回来的，第一条命令要等它就位
    await AdbEnv.ensureLoaded();
    final exe = AdbEnv.exePath;
    try {
      process = await Process.start(
        exe,
        args,
        workingDirectory: workDir,
      );
    } catch (e) {
      return CmdPlusResult(
        exitCode: -1,
        output: '',
        error: '无法启动 adb（$exe）：$e',
      );
    }

    final output = StringBuffer();
    final error = StringBuffer();
    final drains = <Future<void>>[
      process.stdout.transform(utf8.decoder).join().then(output.write),
      process.stderr.transform(utf8.decoder).join().then(error.write),
    ];

    var timedOut = false;
    var exitCode = -1;
    try {
      exitCode = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      try {
        process.kill();
      } catch (_) {
        // 进程可能已经自己退出了
      }
      try {
        exitCode = await process.exitCode.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        exitCode = -1;
      }
    }

    // 进程退出后管道不一定立刻关（adb 派生的子进程可能还握着句柄），等不到就算了
    try {
      await Future.wait(drains).timeout(const Duration(seconds: 5));
    } on TimeoutException {
      // 已收到的输出照样返回
    }

    if (timedOut) {
      final note = '命令超时（${timeout.inSeconds}s），已强制结束：adb ${args.join(' ')}';
      final text = error.toString();
      return CmdPlusResult(
        exitCode: -1,
        output: output.toString(),
        error: text.isEmpty ? note : '$text\n$note',
      );
    }

    return CmdPlusResult(
      exitCode: exitCode,
      output: output.toString(),
      error: error.toString(),
    );
  }

  /// 失败判定：退出码之外，ad-hoc 认 `error:` / `Failure [` 开头的行。
  /// adb 很多错误是打到 stdout 的，退出码仍然是 0。
  static bool _looksFailed(String text) {
    for (final line in text.split('\n')) {
      final trimmed = line.trim().toLowerCase();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('error:') ||
          trimmed.startsWith('failure [') ||
          trimmed.startsWith('adb: error')) {
        return true;
      }
    }
    return false;
  }

  /// 把 `192.168.1.5:5555` 拆成 host + port；不是 ip:port 形式返回 null
  static ({String host, String port})? splitHostPort(String serialNumber) {
    final match =
        RegExp(r'^([0-9a-zA-Z\.\-]+):(\d+)$').firstMatch(serialNumber.trim());
    if (match == null) return null;
    return (host: match.group(1)!, port: match.group(2)!);
  }

  /// `adb devices -l`：设备列表 + 这一轮到底有没有拿到可信结果。
  ///
  /// [ok] 为 false 时（报错、超时）[devices] 不可信，调用方应该保留上一次的列表，
  /// 而不是把界面清成「0 台」。
  static Future<DeviceScanResult> scanDevices({
    bool printOutput = true,
    Duration timeout = deviceTimeout,
  }) async {
    /// Run any commands
    var argsText = 'devices -l';

    final result = await runCmd(
      argsText.split(" "),
      printOutput: printOutput,
      timeout: timeout,
      retryOnTransient: true,
    );

    final text = '${result.output}\n${result.error}';
    final failed = result.exitCode != 0 || _looksFailed(text);

    List<DeviceInfo> devices = [];
    if (!failed) {
      /// Extract the host names from the output.
      var pattern = RegExp(
          r'\n(.+)\b +(offline|device|no device) product:(.+) model:(.+) device:(.+) transport_id:(.+)');
      var matches = pattern.allMatches(result.output);
      for (var match in matches) {
        var serialNumber = match.group(1).toString();
        // adb server 自带 mDNS 自动连接：发现手机广播后会自己建一条 transport，
        // 名字是服务名（xxx._adb-tls-connect._tcp），不是 ip:port。
        // 这是「发现」的重复劳动，本 App 的 mDNS 分区已经负责这件事，
        // 留着会被当成同一台设备的「新地址」，把历史记录里的真实地址覆盖掉。
        if (isMdnsTransportSerial(serialNumber)) continue;
        var state = match.group(2).toString();
        var deviceInfo = DeviceInfo()
          ..serialNumber = serialNumber
          ..state = state
          ..product = match.group(3).toString()
          ..model = match.group(4).toString()
          ..device = match.group(5).toString()
          ..transportId = match.group(6).toString()
          ..wifi = serialNumber.contains(":")
          ..connected = state == DeviceState.device.name;
        devices.add(deviceInfo);
      }
    }

    return DeviceScanResult(
      devices: devices,
      ok: !failed,
      error: result.error,
    );
  }

  static Future<List<DeviceInfo>> devices({
    bool printOutput = true,
  }) async {
    final scan = await scanDevices(printOutput: printOutput);
    return scan.devices;
  }

  /// 判断一个 serial 是不是 adb server 自动 mDNS 连接造出来的「服务名地址」
  ///
  /// 形如 `adb-bb0c022c-Pj0nX2._adb-tls-connect._tcp`：
  /// 前段是手机广播的服务名，后段是固定服务类型，不是可以直接 connect 的地址。
  static bool isMdnsTransportSerial(String serialNumber) {
    final lower = serialNumber.toLowerCase();
    return lower.endsWith('._adb-tls-connect._tcp') ||
        lower.endsWith('._adb-tcp-connect._tcp');
  }

  /// 通过 mDNS 发现局域网里开了无线调试的设备。
  ///
  /// 不写进输出面板：这个命令会跟着 10 秒轮询跑，没必要刷屏。
  /// 返回值里带上 [error]，界面才能区分「扫到了 0 台」和「这台 adb 不支持 mDNS」。
  static Future<MdnsScanResult> mdnsServices({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    CmdPlusResult result;
    try {
      // 内部自带超时会杀进程，外面的 timeout 只是兜底
      result = await runCmd(['mdns', 'services'],
              printOutput: false, timeout: timeout)
          .timeout(timeout + const Duration(seconds: 5));
    } on TimeoutException {
      return const MdnsScanResult(services: [], error: '扫描超时');
    } catch (e) {
      return MdnsScanResult(services: const [], error: '扫描失败：$e');
    }

    final output = result.output;
    final errorText = result.error.trim();
    final hasHeader = output.contains('List of discovered mdns services');

    final services = <MdnsService>[];
    final seen = <String>{};
    for (final raw in output.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('List of')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 3) continue;
      final service = MdnsService(
        name: parts[0],
        type: parts[1],
        address: parts[2],
        deviceSerial: MdnsService.parseSerial(parts[0]),
      );
      if (!service.address.contains(':')) continue;
      // 地址没解析出来的广播会报 0.0.0.0（或回环），这种 connect 必然失败，别放进列表
      final host = service.address.split(':').first;
      if (host.isEmpty || host == '0.0.0.0' || host == '127.0.0.1') continue;
      if (seen.add(service.key)) services.add(service);
    }

    // 有解析结果、或明确输出了表头，都算命令跑通了
    if (services.isNotEmpty || hasHeader) {
      return MdnsScanResult(services: services);
    }
    if (errorText.isNotEmpty) {
      return MdnsScanResult(services: const [], error: _mdnsFailureMessage(errorText));
    }
    return const MdnsScanResult(services: []);
  }

  /// 把 mDNS 扫描的报错翻成用户能看懂的短句
  static String _mdnsFailureMessage(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('unknown command') ||
        lower.contains('unknown service') ||
        lower.contains('not supported')) {
      return '当前 adb 不支持 mDNS（版本过旧，需升级 platform-tools）';
    }
    if (lower.contains('bonjour')) {
      return '缺少 Bonjour 服务，旧版 adb 需要安装 Bonjour 才能做 mDNS 发现';
    }
    final first = text
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    return first.isEmpty ? '扫描失败' : first;
  }

  // connect to a device
  static Future<bool> connect(String host) async {
    var argsText = 'connect $host';
    final result = await runCmd(
      argsText.split(" "),
      timeout: const Duration(seconds: 25),
    );

    return result.output.contains('connected to') ||
        result.output.contains('already connected');
  }

  /// disconnect from a device
  static Future<bool> disconnect(String host) async {
    var argsText = 'disconnect $host';
    final result = await runCmd(
      argsText.split(" "),
      timeout: const Duration(seconds: 20),
    );

    return result.output.contains('disconnected ');
  }

  /// 无线调试配对：`adb pair <host:port> <code>`
  ///
  /// [host] 必须是手机「使用配对码配对设备」弹窗里显示的 IP:端口，
  /// 和「无线调试」主页面的连接端口不是一个数。配对成功只代表建立了信任，
  /// 还需要对连接端口执行一次 [connect]。
  ///
  /// 配对码会写进命令行，所以输出面板里用 * 脱敏，避免明文留在日志里。
  /// [fromQr] 为 true 时是扫二维码配对（密码是二维码里带的 12 位随机串），
  /// 失败提示要按「重新生成二维码」来引导，而不是让用户核对 6 位验证码。
  static Future<PairOutcome> pair(
    String host,
    String code, {
    bool fromQr = false,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    CmdPlusResult result;
    try {
      result = await runCmd(
        ['pair', host, code],
        argsSerialize: (_) => 'pair $host ******',
        timeout: timeout,
      ).timeout(timeout + const Duration(seconds: 5));
    } on TimeoutException {
      return PairOutcome(
        success: false,
        message: fromQr
            ? '扫码配对超时，请重新生成二维码再扫一次'
            : '配对超时，请确认手机端配对弹窗没有关闭后重试',
        host: host,
      );
    } catch (e) {
      return PairOutcome(success: false, message: '配对失败：$e', host: host);
    }

    final text = '${result.output}\n${result.error}';

    final serial =
        RegExp(r'guid=adb-([^-\]\s]+)').firstMatch(text)?.group(1)?.trim();

    if (text.contains('Successfully paired')) {
      return PairOutcome(
        success: true,
        message: '配对成功',
        host: host,
        deviceSerial: serial,
      );
    }

    return PairOutcome(
      success: false,
      message: fromQr ? _qrPairFailureMessage(text) : _pairFailureMessage(text),
      host: host,
    );
  }

  /// 把 adb pair 的报错翻成用户能行动的提示
  static String _pairFailureMessage(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('wrong pairing code') || lower.contains('wrong')) {
      return '配对码不正确，请在手机上重新打开配对码弹窗，核对 6 位验证码';
    }
    if (lower.contains('already paired') || lower.contains('known device')) {
      return '这台设备已经配对过了，直接点 Connect 连接即可';
    }
    if (lower.contains('10061') ||
        lower.contains('refused') ||
        lower.contains('failed to connect') ||
        lower.contains('cannot connect')) {
      return '连不上该端口，确认填的是「配对端口」，且手机端配对弹窗还开着';
    }
    if (lower.contains('protocol fault')) {
      return '手机端无线调试没有开启，或端口填错了';
    }
    return _firstLine(text, '配对失败，请重试');
  }

  /// 扫码配对的失败提示
  static String _qrPairFailureMessage(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('wrong') ||
        lower.contains('spake2') ||
        lower.contains('protocol fault')) {
      return '配对握手失败，二维码可能已经失效，请重新生成再扫';
    }
    if (lower.contains('already paired') || lower.contains('known device')) {
      return '这台设备已经配对过了，直接点 Connect 连接即可';
    }
    if (lower.contains('refused') ||
        lower.contains('cannot connect') ||
        lower.contains('failed to connect')) {
      return '连不上手机广播的配对端口，确认手机和电脑在同一网段、且二维码没过期';
    }
    return _firstLine(text, '扫码配对失败，请重新生成二维码再试');
  }

  static String _firstLine(String text, String fallback) {
    final first = text
        .trim()
        .split('\n')
        .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '');
    return first.isEmpty ? fallback : first.trim();
  }

  static Future<void> install(
      DeviceInfo? selectedDevice, List<XFile> apkFileList) async {
    if (selectedDevice == null) {
      return;
    }

    for (var apkFile in apkFileList) {
      await installPath(selectedDevice.serialNumber, apkFile.path);
    }
  }

  /// 装一个 apk / 一组 split apk 里的一条。
  /// 超时给到 5 分钟：大包 + 慢速 USB 在真机上确实会跑很久。
  static Future<void> installPath(String serialNumber, String path) async {
    var args = ['-s', serialNumber, 'install', '-r', path];
    await runCmd(
      args,
      argsSerialize: (args) {
        return args
            .asMap()
            .entries
            .map((entry) {
              if (args.length - entry.key <= 1) {
                return '"${entry.value}"';
              }
              return entry.value;
            })
            .toList()
            .join(" ");
      },
      timeout: const Duration(minutes: 5),
    );
  }

  static Future<void> push(
    DeviceInfo? selectedDevice,
    List<XFile> apkFileList,
    {String targetDir = "/sdcard/ADBTools/"}
  ) async {
    if (selectedDevice == null) {
      return;
    }

    for (var apkFile in apkFileList) {
      await pushPath(
        selectedDevice.serialNumber,
        apkFile.path,
        targetDir: targetDir,
        remoteName: apkFile.name,
      );
    }
  }

  /// 推一个文件到 [targetDir]。
  /// 超时给到 10 分钟：`push --sync` 大文件走 USB 2.0 也就几 MB/s。
  static Future<void> pushPath(
    String serialNumber,
    String path, {
    String targetDir = "/sdcard/ADBTools/",
    String? remoteName,
  }) async {
    final name = remoteName ??
        path.split(RegExp(r'[\\/]')).where((part) => part.isNotEmpty).last;
    var args = [
      '-s',
      serialNumber,
      'push',
      '--sync',
      path,
      '$targetDir$name'
    ];

    await runCmd(
      args,
      argsSerialize: (args) {
        return args
            .asMap()
            .entries
            .map((entry) {
              if (args.length - entry.key <= 2) {
                return '"${entry.value}"';
              }
              return entry.value;
            })
            .toList()
            .join(" ");
      },
      timeout: const Duration(minutes: 10),
    );
  }

  static openTcpipPort(String serialNumber) async {
    var argsText = '-s $serialNumber tcpip 5555';
    await runCmd(
      argsText.split(" "),
      timeout: const Duration(seconds: 30),
    );

    // tcpip 之后 adb 会短暂重启手机端 adbd，等它把端口监听起来再读属性，
    // 否则 getprop 常常读到空值，用户看到「端口没开」但其实是还没就绪。
    await Future.delayed(const Duration(milliseconds: 800));
  }

  /// 关闭 TCP/IP：`adb usb` 让 adbd 回到 USB 模式，`service.adb.tcp.port` 被清掉。
  ///
  /// 和开端口一样会重启手机端 adbd，所以同样等 800 ms 再让界面刷新。
  /// 注意这跟 [disconnect] 不是一回事：disconnect 只断开某条 `ip:port` 连接，
  /// 端口还在监听；这里改的是 adbd 本身的监听模式。
  /// 在 Wi-Fi 行上执行会当场掉线，属预期行为。
  ///
  /// 返回 `ok=false` 时 `error` 是 adb 返回的第一行原因。
  static Future<({bool ok, String? error})> closeTcpipPort(
      String serialNumber) async {
    final result = await runCmd(
      ['-s', serialNumber, 'usb'],
      timeout: const Duration(seconds: 30),
    );

    await Future.delayed(const Duration(milliseconds: 800));

    // 判定顺序：
    // 1. 输出「restarting in USB mode」= 成功（Wi-Fi 行也是先打这句再掉线）；
    // 2. 明确报错（device not found / offline / error:）直接判失败：设备已经
    //    不在了，getprop 同样读空，不能让它落进「端口为空 = 关闭成功」那一支；
    // 3. 其余按 service.adb.tcp.port 判断，读回来说明还开着，读空说明切走了。
    final text = '${result.output}\n${result.error}';
    final switched = text.contains('restarting in USB mode');
    final failed = !switched && (result.exitCode != 0 || _looksFailed(text));

    if (!failed && (switched || (await getTcpipPort(serialNumber)).isEmpty)) {
      return (ok: true, error: null);
    }

    final firstLine = text
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    return (
      ok: false,
      error: firstLine.isEmpty ? '关闭 TCP/IP 失败' : firstLine,
    );
  }

  static Future<bool> checkTcpipOpened(String serialNumber) async {
    return (await getTcpipPort(serialNumber)).isNotEmpty;
  }

  static Future<String> getTcpipPort(String serialNumber) async {
    var argsText = '-s $serialNumber shell getprop service.adb.tcp.port';
    var result = await runCmd(
      argsText.split(" "),
      timeout: const Duration(seconds: 15),
    );

    return RegExp(r'\d+').hasMatch(result.output) ? result.output.trim() : '';
  }

  static Future<String> getDeviceIp(String serialNumber) async {
    var argsText = '-s $serialNumber shell ip addr show wlan0';
    final result = await runCmd(
      argsText.split(" "),
      timeout: const Duration(seconds: 15),
    );

    if (result.error.isNotEmpty) {
      return "";
    }

    return getIp(result.output);
  }

  static String getIp(String text) {
    var pattern = RegExp(r'inet\s(\d+?\.\d+?\.\d+?\.\d+?)/\d+');
    var allMatches = pattern.allMatches(text);
    if (allMatches.isNotEmpty) {
      return allMatches.first.group(1).toString();
    }
    return "";
  }

  /// 一键切到 Wi-Fi：开 tcpip → 读 IP → connect。
  ///
  /// 以前要用户先点「Open TCP/IP」再点「Connect over Wi-Fi」，中间还得等
  /// adbd 重启；这里把三步串起来，失败时把原因带回去。
  /// 返回 `address` 形如 `192.168.1.5:5555`，失败时 `error` 非 null。
  static Future<({String? address, String? error})> switchToWifi(
      String serialNumber) async {
    await openTcpipPort(serialNumber);

    var port = await getTcpipPort(serialNumber);
    if (port.isEmpty) port = '5555';

    String ip = '';
    for (var attempt = 0; attempt < 3; attempt++) {
      ip = await getDeviceIp(serialNumber);
      if (ip.isNotEmpty) break;
      await Future.delayed(const Duration(milliseconds: 600));
    }
    if (ip.isEmpty) {
      return (
        address: null,
        error: '读不到 $serialNumber 的 Wi-Fi IP，确认手机已连上 Wi-Fi',
      );
    }

    final address = '$ip:$port';
    final connected = await connect(address);
    if (!connected) {
      return (
        address: null,
        error: '连不上 $address，确认电脑和手机在同一网段',
      );
    }
    return (address: address, error: null);
  }

  static void startShizuku(String serialNumber) {
    var argsText =
        '-s $serialNumber shell sh /sdcard/Android/data/moe.shizuku.privileged.api/start.sh';
    runCmd(argsText.split(" "));
  }

  static void startShizuku2(String serialNumber, ShizukuPackageInfo info) {
    var libDir = info.primaryCpuAbi;
    if (libDir == "arm64-v8a") {
      libDir = "arm64";
    }
    var argsText =
        '-s $serialNumber shell ${info.legacyNativeLibraryDir}/$libDir/libshizuku.so';
    runCmd(argsText.split(" "));
  }

  /// 按 Shizuku 版本自动挑启动方式（1086 之前没有 libshizuku.so，只能跑 start.sh）。
  ///
  /// 返回 false 表示手机上没有可用的 Shizuku，界面可以提示用户先装/先授权。
  static Future<bool> startShizukuAuto(String serialNumber) async {
    ShizukuPackageInfo info;
    try {
      info = await getShizukuPackageInfo(serialNumber);
    } catch (_) {
      return false;
    }
    final version = int.tryParse(info.versionCode);
    if (version == null || version < 1086) {
      startShizuku(serialNumber);
      return true;
    }
    startShizuku2(serialNumber, info);
    return true;
  }

  /// 获取Shizuku版本信息
  /// versionCode=1086 minSdk=24 targetSdk=36
  /// versionName=13.6.0.r1086.2650830c
  static Future<ShizukuPackageInfo> getShizukuPackageInfo(
      String serialNumber) async {
    var argsText =
        '-s $serialNumber shell dumpsys package moe.shizuku.privileged.api';
    var result = await runCmd(argsText.split(" "), printOutput: false);

    var vCode =
        RegExp(r'versionCode=(\d+)').firstMatch(result.output)?.group(1);
    var legacyNativeLibraryDir = RegExp(r'legacyNativeLibraryDir=(.+)')
        .firstMatch(result.output)
        ?.group(1);
    var primaryCpuAbi =
        RegExp(r'primaryCpuAbi=(.+)').firstMatch(result.output)?.group(1);
    return ShizukuPackageInfo()
      ..versionCode = vCode!
      ..legacyNativeLibraryDir = legacyNativeLibraryDir!
      ..primaryCpuAbi = primaryCpuAbi!;
  }

  /// 获取设备的品牌、市场名称和型号
  /// ro.product.marketname 通常包含友好的市场名称（如 "Redmi K40S"）
  /// ro.product.brand 包含品牌（如 "Xiaomi"）
  /// 部分设备没有 marketname 属性，返回空字符串
  static Future<({String? brand, String? marketName, String? modelName})>
      getDeviceBrandMarketAndModel(String serialNumber) async {
    final brandFuture = runCmd(
      ['-s', serialNumber, 'shell', 'getprop', 'ro.product.brand'],
      printOutput: false,
      timeout: enrichTimeout,
    );
    final marketFuture = runCmd(
      ['-s', serialNumber, 'shell', 'getprop', 'ro.product.marketname'],
      printOutput: false,
      timeout: enrichTimeout,
    );
    final modelFuture = runCmd(
      ['-s', serialNumber, 'shell', 'getprop', 'ro.product.model'],
      printOutput: false,
      timeout: enrichTimeout,
    );

    final brandResult = await brandFuture;
    final marketResult = await marketFuture;
    final modelResult = await modelFuture;

    String brand = brandResult.output.trim();
    String marketName = marketResult.output.trim();
    String modelName = modelResult.output.trim();

    String? finalBrand = brand.isEmpty ? null : brand;
    String? finalMarketName = marketName.isEmpty ? null : marketName;
    String? finalModelName = modelName.isEmpty ? null : modelName;

    return (
      brand: finalBrand,
      marketName: finalMarketName,
      modelName: finalModelName,
    );
  }

  /// 获取设备上已安装的包名列表，用于输入补全的包名候选。
  /// 解析 `adb shell pm list packages` 的输出，每行形如 `package:com.foo`。
  static Future<List<String>> getInstalledPackages(String serialNumber) async {
    final result = await runCmd(
      ['-s', serialNumber, 'shell', 'pm', 'list', 'packages'],
      printOutput: false,
    );

    final List<String> packages = <String>[];
    for (final String line in result.output.split('\n')) {
      final String trimmed = line.trim();
      const String prefix = 'package:';
      if (trimmed.startsWith(prefix)) {
        packages.add(trimmed.substring(prefix.length));
      }
    }
    return packages;
  }

  /// 启动黑域
  static void startBrevent(String serialNumber) {
    var argsText =
        '-s $serialNumber shell sh /data/data/me.piebridge.brevent/brevent.sh';
    runCmd(argsText.split(" "));
  }

  /*
  设备硬件标识（用于把同一台设备的多个连接地址归并成一条记录）
  */

  /// 读取设备硬件标识。优先 ro.serialno（USB / WiFi 一致），
  /// 取不到时退回 ro.boot.serialno，最后退回 android_id。
  /// 返回 null 表示设备当前读不到（离线、未授权）。
  static Future<String?> getDeviceHardwareId(String serialNumber) async {
    for (final prop in const ['ro.serialno', 'ro.boot.serialno']) {
      final result = await runCmd(
        ['-s', serialNumber, 'shell', 'getprop', prop],
        printOutput: false,
      );
      final value = result.output.trim();
      if (value.isNotEmpty && value.toLowerCase() != 'unknown') {
        return value;
      }
    }

    final androidId = await runCmd(
      [
        '-s',
        serialNumber,
        'shell',
        'settings',
        'get',
        'secure',
        'android_id',
      ],
      printOutput: false,
    );

    final id = androidId.output.trim();
    if (id.isEmpty || id.toLowerCase() == 'null') return null;
    // 加前缀避免和历史设备序列号撞车
    return 'android_id:$id';
  }

  /*
  设备自定义名称（保存在手机端 settings 里，跨电脑可恢复）
  */

  /// 手机端保存自定义名称使用的 settings key
  static const String aliasSettingsKey = 'adb_tools_device_name';

  /// 写入值的编码前缀。名称里可能出现空格、中文、引号，直接写进
  /// `settings put` 会被 runInShell 的参数解析拆开，所以统一 base64 编码后写入。
  static const String _aliasValuePrefix = 'b64:';

  /// 读取手机端保存的自定义名称。
  ///
  /// 返回 null 表示「设备上没设置过」或「设备当前读不到」（离线/未授权），
  /// 调用方应该保留本机镜像里的值。
  static Future<String?> getDeviceAlias(String serialNumber) async {
    final result = await runCmd(
      [
        '-s',
        serialNumber,
        'shell',
        'settings',
        'get',
        'global',
        aliasSettingsKey,
      ],
      printOutput: false,
    );

    return parseDeviceAliasOutput(result.output);
  }

  /// 解析 `settings get` 的输出，兼容历史裸值与 base64 编码值。
  static String? parseDeviceAliasOutput(String output) {
    final raw = output.trim();
    if (raw.isEmpty) return null;
    if (raw.toLowerCase() == 'null') return null;

    if (raw.startsWith(_aliasValuePrefix)) {
      try {
        final encoded = raw.substring(_aliasValuePrefix.length);
        return utf8.decode(base64Url.decode(base64Url.normalize(encoded)));
      } catch (e) {
        return null;
      }
    }

    // 没有前缀时按原文处理，兼容手工写入的值
    return raw;
  }

  /// 把自定义名称写入手机端。空字符串等同于清除。
  static Future<bool> setDeviceAlias(String serialNumber, String alias) async {
    final trimmed = alias.trim();
    if (trimmed.isEmpty) {
      return clearDeviceAlias(serialNumber);
    }

    final encoded =
        '$_aliasValuePrefix${base64UrlEncode(utf8.encode(trimmed))}';
    final result = await runCmd(
      [
        '-s',
        serialNumber,
        'shell',
        'settings',
        'put',
        'global',
        aliasSettingsKey,
        encoded,
      ],
      printOutput: false,
    );

    final text = '${result.output}${result.error}'.toLowerCase();
    return !text.contains('error') && !text.contains('exception');
  }

  /// 删除手机端保存的自定义名称
  static Future<bool> clearDeviceAlias(String serialNumber) async {
    final result = await runCmd(
      [
        '-s',
        serialNumber,
        'shell',
        'settings',
        'delete',
        'global',
        aliasSettingsKey,
      ],
      printOutput: false,
    );

    final text = '${result.output}${result.error}'.toLowerCase();
    return !text.contains('error') && !text.contains('exception');
  }
}

class ShizukuPackageInfo {
  late String versionCode;
  late String legacyNativeLibraryDir;
  late String primaryCpuAbi;
}
