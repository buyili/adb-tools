import 'dart:async';
import 'dart:convert';

import 'package:adb_tools/models/device.dart';
import 'package:adb_tools/models/mdns_service.dart';
import 'package:adb_tools/providers/app_provider.dart';
import 'package:adb_tools/providers/output_text_model.dart';
import 'package:adb_tools/utils/cmd_plus_wrap.dart';
import 'package:cmd_plus/cmd_plus.dart';
import 'package:cross_file/cross_file.dart';

import '../models/cmd_task.dart';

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

class ADBUtils {
  static final cmdPlus = CmdPlusWrap();
  static const cmd = 'adb';

  static Future<CmdPlusResult> runCmd(
    List<String> args, {
    ArgsSerializeCallback? argsSerialize,
    bool printOutput = true,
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

    final result = await cmdPlus.run(
      cmd,
      args,

      /// Running in detached mode, so the process will not automatically print
      /// the output.
      mode: const CmdPlusMode.detached(),
      throwOnError: false,
      workingDirectory: workDir,
    );

    if (printOutput) {
      notifier.updateTask(taskIndex,
          '${result.error.isNotEmpty ? result.error : result.output}\n');
      notifier.updateTaskStatus(taskIndex, CmdTaskStatus.success);
    }

    return result;
  }

  static Future<List<DeviceInfo>> devices({
    bool printOutput = true,
  }) async {
    /// Run any commands
    var argsText = 'devices -l';

    final result = await runCmd(argsText.split(" "), printOutput: printOutput);

    List<DeviceInfo> devices = [];
    if (result.error.isEmpty) {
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

    cmdPlus.close();

    return devices;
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
  ///
  /// 判定失败不看 exitCode：CmdPlusWrap 透出的 exitCode 来源不可靠，
  /// 改用输出里的表头（`List of discovered mdns services`）配合 stderr 判断。
  static Future<MdnsScanResult> mdnsServices() async {
    CmdPlusResult result;
    try {
      result = await runCmd(['mdns', 'services'], printOutput: false)
          .timeout(const Duration(seconds: 5));
    } on TimeoutException {
      cmdPlus.close();
      return const MdnsScanResult(services: [], error: '扫描超时');
    } catch (e) {
      cmdPlus.close();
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

    cmdPlus.close();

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
    final result = await runCmd(argsText.split(" "));

    cmdPlus.close();

    return result.output.contains('connected to');
  }

  /// disconnect from a device
  static Future<bool> disconnect(String host) async {
    var argsText = 'disconnect $host';
    final result = await runCmd(argsText.split(" "));

    cmdPlus.close();

    return result.output.contains('disconnected ');
  }

  /// 无线调试配对：`adb pair <host:port> <code>`
  ///
  /// [host] 必须是手机「使用配对码配对设备」弹窗里显示的 IP:端口，
  /// 和「无线调试」主页面的连接端口不是一个数。配对成功只代表建立了信任，
  /// 还需要对连接端口执行一次 [connect]。
  ///
  /// 配对码会写进命令行，所以输出面板里用 * 脱敏，避免明文留在日志里。
  static Future<PairOutcome> pair(String host, String code) async {
    CmdPlusResult result;
    try {
      result = await runCmd(
        ['pair', host, code],
        argsSerialize: (_) => 'pair $host ******',
      ).timeout(const Duration(seconds: 25));
    } on TimeoutException {
      cmdPlus.close();
      return PairOutcome(
        success: false,
        message: '配对超时，请确认手机端配对弹窗没有关闭后重试',
        host: host,
      );
    } catch (e) {
      cmdPlus.close();
      return PairOutcome(success: false, message: '配对失败：$e', host: host);
    }

    final text = '${result.output}\n${result.error}';
    cmdPlus.close();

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
      message: _pairFailureMessage(text),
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
    final first = text
        .trim()
        .split('\n')
        .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '');
    return first.isEmpty ? '配对失败，请重试' : first.trim();
  }

  static Future<void> install(
      DeviceInfo? selectedDevice, List<XFile> apkFileList) async {
    if (selectedDevice == null) {
      return;
    }

    for (var apkFile in apkFileList) {
      var args = [
        '-s',
        selectedDevice.serialNumber,
        'install',
        '-r',
        apkFile.path
      ];
      await runCmd(args, argsSerialize: (args) {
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
      });

      cmdPlus.close();
    }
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
      var args = [
        '-s',
        selectedDevice.serialNumber,
        'push',
        '--sync',
        apkFile.path,
        '$targetDir${apkFile.name}'
      ];

      await runCmd(args, argsSerialize: (args) {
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
      });
    }
    cmdPlus.close();
  }

  static openTcpipPort(String serialNumber) async {
    var argsText = '-s $serialNumber tcpip 5555';
    await runCmd(argsText.split(" "));

    cmdPlus.close();
  }

  static Future<bool> checkTcpipOpened(String serialNumber) async {
    return (await getTcpipPort(serialNumber)).isNotEmpty;
  }

  static Future<String> getTcpipPort(String serialNumber) async {
    var argsText = '-s $serialNumber shell getprop service.adb.tcp.port';
    var result = await runCmd(argsText.split(" "));

    cmdPlus.close();
    return RegExp(r'\d+').hasMatch(result.output) ? result.output.trim() : '';
  }

  static Future<String> getDeviceIp(String serialNumber) async {
    var argsText = '-s $serialNumber shell ip addr show wlan0';
    final result = await runCmd(argsText.split(" "));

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
    );
    final marketFuture = runCmd(
      ['-s', serialNumber, 'shell', 'getprop', 'ro.product.marketname'],
      printOutput: false,
    );
    final modelFuture = runCmd(
      ['-s', serialNumber, 'shell', 'getprop', 'ro.product.model'],
      printOutput: false,
    );

    final brandResult = await brandFuture;
    final marketResult = await marketFuture;
    final modelResult = await modelFuture;

    cmdPlus.close();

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
    cmdPlus.close();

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
        cmdPlus.close();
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
    cmdPlus.close();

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
    cmdPlus.close();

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
    cmdPlus.close();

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
    cmdPlus.close();

    final text = '${result.output}${result.error}'.toLowerCase();
    return !text.contains('error') && !text.contains('exception');
  }
}

class ShizukuPackageInfo {
  late String versionCode;
  late String legacyNativeLibraryDir;
  late String primaryCpuAbi;
}
