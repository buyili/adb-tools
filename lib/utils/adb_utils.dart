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

  /// 通过 mDNS 发现局域网里开了无线调试的设备。
  ///
  /// 不写进输出面板：这个命令会跟着 10 秒轮询跑，没必要刷屏。
  /// 老版本 adb 需要安装 Bonjour 才有 mDNS，失败时返回空列表即可。
  static Future<List<MdnsService>> mdnsServices() async {
    final result = await runCmd(['mdns', 'services'], printOutput: false);

    final services = <MdnsService>[];
    final seen = <String>{};
    if (result.error.isEmpty) {
      for (final raw in result.output.split('\n')) {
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
        if (seen.add(service.key)) services.add(service);
      }
    }

    cmdPlus.close();

    return services;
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
