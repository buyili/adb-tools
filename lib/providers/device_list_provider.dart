import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/models/mdns_service.dart';
import 'package:adb_tools/utils/adb_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';

/// mDNS 扫描的进行状态，界面据此显示「扫描中 / 扫到几台 / 没有设备 / 不支持」
enum MdnsScanState {
  /// 还没扫过（应用刚启动）
  idle,

  /// 正在执行 `adb mdns services`
  scanning,

  /// 扫描成功，且发现至少一台设备
  ok,

  /// 扫描成功，但一台都没发现
  empty,

  /// 命令本身失败（不支持 mDNS、超时等）
  failed,
}

/// 一次 mDNS 扫描的状态快照
class MdnsScanStatus {
  final MdnsScanState state;

  /// 原始发现的服务数（已去重，未过滤掉已连接设备）
  final int found;

  /// 失败原因，仅 [MdnsScanState.failed] 时有值
  final String? error;

  /// 本次扫描开始 / 结束时间
  final DateTime? startedAt;
  final DateTime? finishedAt;

  const MdnsScanStatus({
    this.state = MdnsScanState.idle,
    this.found = 0,
    this.error,
    this.startedAt,
    this.finishedAt,
  });

  Duration? get duration => (startedAt == null || finishedAt == null)
      ? null
      : finishedAt!.difference(startedAt!);

  /// 距上次扫描结束过了多久，界面用它显示「5s ago」
  Duration? get age =>
      finishedAt == null ? null : DateTime.now().difference(finishedAt!);
}

class DeviceListNotifier extends ChangeNotifier {
  List<DeviceInfo> historyDevices = [];
  List<DeviceInfo> connectedDevices = [];
  List<DeviceInfo> mdnsDevices = [];
  List<DeviceInfo> allDevices = [];

  /// mDNS 扫描状态，默认还没扫过
  MdnsScanStatus mdnsStatus = const MdnsScanStatus();

  void setMdnsScanStatus(MdnsScanStatus status) {
    mdnsStatus = status;
    notifyListeners();
  }

  void setHistoryDevices(List<Device> devices) {
    if (devices.isEmpty) {
      historyDevices = [];
    } else {
      historyDevices = (devices[0] is DeviceInfo)
          ? devices as List<DeviceInfo>
          : devices.map((device) => DeviceInfo.fromDevice(device)).toList();
    }
    _rebuild();
  }

  void setConnectedDevices(List<DeviceInfo> devices) {
    connectedDevices = devices;
    _rebuild();
  }

  /// mDNS 发现到的、还没连上的设备
  void setMdnsDevices(List<DeviceInfo> devices) {
    mdnsDevices = devices;
    _rebuild();
  }

  void addHistoryDevice(Device device) {
    device is DeviceInfo
        ? historyDevices.add(device)
        : historyDevices.add(DeviceInfo.fromDevice(device));
    _rebuild();
  }

  /// 删除历史设备。按设备身份删除，避免同一台设备残留旧地址的条目。
  void removeHistoryDevice(Device device) {
    historyDevices.removeWhere((item) => item.isSameDevice(device));
    _rebuild();
  }

  /// 把本机镜像里的自定义名称套到已连接 / 历史设备上，并重新合并列表。
  ///
  /// 以 [aliases] 为准：镜像里没有该设备就清空自定义名称，回退显示设备真实名称。
  void applyAliases(Map<String, String> aliases) {
    for (final device in [
      ...connectedDevices,
      ...historyDevices,
      ...mdnsDevices,
    ]) {
      final alias = _lookupAlias(aliases, device);
      device.customName = alias;
    }
    _rebuild();
  }

  void _rebuild() {
    allDevices = merge(connectedDevices, historyDevices, mdnsDevices);
    notifyListeners();
  }
}

/// 取设备的自定义名称。优先按身份键查（地址变了也能命中），
/// 再按地址兜底，兼容旧版本以地址为键写入的镜像。
String? _lookupAlias(Map<String, String> aliases, Device device) {
  final alias = aliases[device.identityKey] ?? aliases[device.serialNumber];
  final trimmed = alias?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

List<DeviceInfo> merge(
  List<DeviceInfo> connectedDeviceInfos,
  List<DeviceInfo> historyDeviceInfos, [
  List<DeviceInfo> mdnsDeviceInfos = const [],
]) {
  var tempC = connectedDeviceInfos.map((item) => item.clone()).toList();
  var tempH = historyDeviceInfos.map((item) => item.clone()).toList();
  var tempM = mdnsDeviceInfos.map((item) => item.clone()).toList();

  if (tempC.isNotEmpty && tempH.isNotEmpty) {
    for (var connedItem in tempC) {
      // 同一台设备可能因为地址变化在历史里留下旧地址的条目，按身份判断
      var idx = tempH.indexWhere((device) => device.isSameDevice(connedItem));
      if (idx == -1) continue;
      tempH[idx].customName ??= connedItem.customName;
      tempH.removeAt(idx);
    }
  }

  // mDNS 只用来发现「还没连上」的设备：已经连上的地址或设备不再重复列一遍
  tempM = tempM.where((discovered) {
    final sameAddress =
        tempC.any((item) => item.serialNumber == discovered.serialNumber);
    if (sameAddress) return false;
    final hardwareId = discovered.hardwareId;
    if (hardwareId != null && hardwareId.isNotEmpty) {
      final alreadyConnected =
          tempC.any((item) => item.hardwareId == hardwareId);
      if (alreadyConnected) return false;
    }
    return true;
  }).toList();

  var connectedTitle = DeviceInfo()
    ..isTitle = true
    ..name = 'Connected devices: ${tempC.length}';
  var mdnsTitle = DeviceInfo()
    ..isTitle = true
    // 标记这个标题属于 mDNS 分区，界面据此挂上扫描状态徽标
    ..state = mdnsDeviceState
    ..name = 'Discovered via mDNS: ${tempM.length}';
  var previouslyTitle = DeviceInfo()
    ..isTitle = true
    ..name = 'Previously connected devices: ${tempH.length}';

  if (historyDeviceInfos.isEmpty &&
      connectedDeviceInfos.isEmpty &&
      mdnsDeviceInfos.isEmpty) {
    return [connectedTitle, mdnsTitle, previouslyTitle];
  }

  return [
    connectedTitle,
    ...tempC,
    // 分区标题常驻：扫不到设备时也要能看到「扫过了、没发现 / 不支持 mDNS」
    mdnsTitle,
    ...tempM,
    previouslyTitle,
    ...tempH,
  ];
}

final deviceListNotifierProvider =
    ChangeNotifierProvider<DeviceListNotifier>((ref) {
  return DeviceListNotifier();
});

final selectedDeviceProvider = StateProvider<DeviceInfo?>((ref) {
  return null;
});

/// 上一轮刷新是否还在跑。
///
/// 10 秒一次的轮询撞上 adb server 卡死时，旧代码会一轮接一轮地起新进程
/// （单条命令要等到 120 秒超时才回来），后台能堆出十几个 `adb devices -l`。
/// 上一轮没回来就直接跳过这一轮。
bool _refreshInFlight = false;

/// adb 卡死过：只在「无响应 ↔ 恢复」翻转时各提示一次，不每轮刷屏。
bool _adbStalled = false;

/// MainPage 那层 `ScaffoldMessenger` 的 key。
///
/// 轮询跑在 provider 里，`ref.context` 指向 MainPage 自身；而 MainPage 自己
/// 又包了一层 `ScaffoldMessenger`（main_page.dart）。从 MainPage 的 context
/// 往上找，只会找到 MaterialApp 那层根 messenger，那层底下没有注册任何
/// Scaffold，`showSnackBar` 进去等于扔进黑洞——提示永远不显示。
/// 所以这里直接拿 MainPage 那层 messenger 的 key 来弹。
final GlobalKey<ScaffoldMessengerState> appScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

Future<void> refreshDeviceList(WidgetRef ref, {bool printOutput = true}) async {
  if (_refreshInFlight) return;
  _refreshInFlight = true;
  try {
    final deviceListNotifier = ref.read(deviceListNotifierProvider);
    final scan = await ADBUtils.scanDevices(printOutput: printOutput);

    if (!scan.ok) {
      // 这轮拿不到可信结果：保留上一次的设备列表，别把界面清成「0 台」。
      _noteStalled(scan.error);
      return;
    }
    _clearStalled();

    List<DeviceInfo> tempConnectedDevices = scan.devices;

    // 对已连接的设备获取友好的品牌和型号名称
    await _enrichDeviceNames(tempConnectedDevices);

    // 套用自定义名称（手机端为准，本机镜像兜底）
    await _applyDeviceAliases(tempConnectedDevices);

    deviceListNotifier.setConnectedDevices(tempConnectedDevices);

    // mDNS 发现局域网里开着无线调试的设备（只列还没连上的）
    await _scanMdns(deviceListNotifier);

    var selectedDevice = ref.read(selectedDeviceProvider);
    if (selectedDevice != null) {
      var idx = tempConnectedDevices.indexWhere(
          (ele) => ele.serialNumber == selectedDevice.serialNumber);
      ref.read(selectedDeviceProvider.notifier).state =
          idx != -1 ? tempConnectedDevices[idx] : null;
    }

    // 历史设备（含离线设备）也走本机镜像
    deviceListNotifier.applyAliases(await Db.getDeviceAliases());

    _updateDbDevices(ref, tempConnectedDevices);
  } finally {
    _refreshInFlight = false;
  }
}

/// adb 无响应时的提示：只在本轮第一次卡住时说一句，附上原因首行。
void _noteStalled(String error) {
  if (_adbStalled) return;
  _adbStalled = true;
  final first = error
      .split('\n')
      .map((line) => line.trim())
      .firstWhere((line) => line.isNotEmpty, orElse: () => 'adb 无响应');
  appScaffoldMessengerKey.currentState?.showSnackBar(
    SnackBar(content: Text('adb 无响应，10 秒后重试：$first')),
  );
}

void _clearStalled() {
  if (!_adbStalled) return;
  _adbStalled = false;
  appScaffoldMessengerKey.currentState?.showSnackBar(
    const SnackBar(content: Text('adb 已恢复')),
  );
}

/// mDNS 发现的设备用一个独立的 state 标记，界面据此决定按钮
const String mdnsDeviceState = 'mdns';

/// 把 `adb mdns services` 的结果转成列表条目。
///
/// 地址当 serialNumber（connect 需要它），服务名里的手机序列号当 hardwareId，
/// 这样连上之后能直接和已有记录按身份合并。
DeviceInfo _mdnsServiceToDevice(MdnsService service) {
  return DeviceInfo()
    ..serialNumber = service.address
    ..hardwareId = service.deviceSerial
    ..state = mdnsDeviceState
    ..wifi = true
    ..model = service.deviceSerial ?? (service.needsPairing ? '无线调试' : 'TCP');
}

/// mDNS 自动扫描的间隔。
///
/// 设备列表是 10 秒刷新一次，但 mDNS 每轮都要起一个 adb 子进程，
/// 没必要跟得这么紧：局域网里有没有新设备，30 秒完全够用。
const Duration _mdnsScanInterval = Duration(seconds: 30);

/// 上一轮扫描是否还在跑。轮询和手动扫描可能撞在一起，
/// 靠它跳过重复调用，避免同时起多个 adb 子进程。
bool _mdnsScanInFlight = false;

/// 上次扫描的开始时间，用来做 30 秒节流
DateTime? _mdnsLastScanAt;

/// 扫一次 mDNS，并把过程状态写进 [notifier]。
///
/// [force] 为 true 时忽略 30 秒节流（手动点刷新按钮走这条）。
/// 失败时保留上一次的结果列表：偶发的扫描失败不该把已经列出来的设备清空。
Future<void> _scanMdns(DeviceListNotifier notifier, {bool force = false}) async {
  if (_mdnsScanInFlight) return;

  final lastScanAt = _mdnsLastScanAt;
  if (!force &&
      lastScanAt != null &&
      DateTime.now().difference(lastScanAt) < _mdnsScanInterval) {
    return;
  }

  _mdnsScanInFlight = true;
  _mdnsLastScanAt = DateTime.now();

  final startedAt = DateTime.now();
  notifier.setMdnsScanStatus(
    MdnsScanStatus(state: MdnsScanState.scanning, startedAt: startedAt),
  );

  try {
    final result = await ADBUtils.mdnsServices();
    final devices = result.services.map(_mdnsServiceToDevice).toList();
    final finishedAt = DateTime.now();

    if (!result.ok) {
      notifier.setMdnsScanStatus(MdnsScanStatus(
        state: MdnsScanState.failed,
        error: result.error,
        startedAt: startedAt,
        finishedAt: finishedAt,
      ));
      return;
    }

    notifier.setMdnsDevices(devices);
    notifier.setMdnsScanStatus(MdnsScanStatus(
      state: devices.isEmpty ? MdnsScanState.empty : MdnsScanState.ok,
      found: result.services.length,
      startedAt: startedAt,
      finishedAt: finishedAt,
    ));
  } finally {
    _mdnsScanInFlight = false;
  }
}

/// 手动触发一次 mDNS 扫描（标题右侧的刷新按钮用），不影响其它列表数据
Future<void> scanMdnsNow(WidgetRef ref) async {
  await _scanMdns(ref.read(deviceListNotifierProvider), force: true);
}

/// 本次运行已向手机端确认过自定义名称的 serial，避免 10 秒轮询反复起子进程。
final Set<String> _aliasProbedSerials = {};

/// 为设备套用自定义名称。
///
/// 顺序：本机镜像 → 待同步名称补写 → 在线设备的手机端值（设备端为权威源）。
/// 设备离线或读取失败时保留镜像值，不清空。
Future<void> _applyDeviceAliases(List<DeviceInfo> devices) async {
  if (devices.isEmpty) return;

  final aliases = await Db.getDeviceAliases();

  // 1. 先套本机镜像，离线设备也能显示
  for (final device in devices) {
    device.customName = _lookupAlias(aliases, device);
  }

  final pending = await Db.getPendingAliasSync();

  // 2. 在线设备：补写待同步名称，再探测一次手机端保存的名称
  for (final device in devices.where((device) => device.connected)) {
    final serial = device.serialNumber;
    final deviceKey = device.identityKey;

    final pendingKey = pending.containsKey(deviceKey)
        ? deviceKey
        : (pending.containsKey(serial) ? serial : null);

    if (pendingKey != null) {
      final pendingName = pending[pendingKey] ?? '';
      final pushed = await ADBUtils.setDeviceAlias(serial, pendingName);
      if (pushed) {
        await Db.removePendingAliasSync(pendingKey);
        if (pendingKey != deviceKey) await Db.removePendingAliasSync(deviceKey);
        pending.remove(pendingKey);
        final name = pendingName.trim();
        device.customName = name.isEmpty ? null : name;
        _aliasProbedSerials.add(serial);
        continue;
      }
      // 补写失败：保留本机镜像，下次刷新再试
      continue;
    }

    if (_aliasProbedSerials.contains(serial)) continue;

    final deviceAlias = await ADBUtils.getDeviceAlias(serial);
    _aliasProbedSerials.add(serial);

    final name = deviceAlias?.trim();
    if (name != null && name.isNotEmpty) {
      device.customName = name;
      await Db.setDeviceAlias(deviceKey, name, synced: true);
      aliases[deviceKey] = name;
    }
  }
}

/// 为已连接的设备获取友好的品牌、marketname 和 model
Future<void> _enrichDeviceNames(List<DeviceInfo> devices) async {
  final connectedDevices = devices.where((d) => d.connected).toList();
  if (connectedDevices.isEmpty) return;

  final results = await Future.wait(
    connectedDevices.map((device) async {
      try {
        final (:brand, :marketName, :modelName) =
            await ADBUtils.getDeviceBrandMarketAndModel(device.serialNumber);
        final hardwareId = await _resolveHardwareId(device.serialNumber);
        return (
          device: device,
          brand: brand,
          marketName: marketName,
          modelName: modelName,
          hardwareId: hardwareId,
        );
      } catch (e) {
        return (
          device: device,
          brand: null,
          marketName: null,
          modelName: null,
          hardwareId: null,
        );
      }
    }),
  );

  for (final result in results) {
    final device = result.device;
    if (result.brand != null && result.brand!.isNotEmpty) {
      device.brand = result.brand;
    }
    if (result.marketName != null && result.marketName!.isNotEmpty) {
      device.marketName = result.marketName;
    }
    if (result.modelName != null && result.modelName!.isNotEmpty) {
      device.model = result.modelName;
    }
    final hardwareId = result.hardwareId;
    if (hardwareId != null && hardwareId.isNotEmpty) {
      device.hardwareId = hardwareId;
    }
  }
}

/// 本次运行已读过的硬件标识缓存：地址 -> hardwareId
final Map<String, String?> _hardwareIdCache = {};

/// 没读到的地址允许 30 秒后重试，避免设备刚上线时把 null 缓存成永久结果
final Map<String, int> _hardwareIdRetryAt = {};

/// 读取硬件标识，同一地址读到就不再查，避免 10 秒轮询反复起子进程。
Future<String?> _resolveHardwareId(String serialNumber) async {
  if (_hardwareIdCache.containsKey(serialNumber)) {
    final cached = _hardwareIdCache[serialNumber];
    if (cached != null && cached.isNotEmpty) return cached;
    final retryAt = _hardwareIdRetryAt[serialNumber] ?? 0;
    if (DateTime.now().millisecondsSinceEpoch < retryAt) return null;
  }
  final hardwareId = await ADBUtils.getDeviceHardwareId(serialNumber);
  _hardwareIdCache[serialNumber] = hardwareId;
  if (hardwareId == null || hardwareId.isEmpty) {
    _hardwareIdRetryAt[serialNumber] =
        DateTime.now().millisecondsSinceEpoch + 30 * 1000;
  }
  return hardwareId;
}

/// 同一地址下如果既有带硬件标识的记录、又有不带的历史记录（早期竞态留下的），
/// 把标识补齐，让它们能被身份合并去掉。返回补齐的条数。
int propagateHardwareIdByAddress(List<Device> devices) {
  final byAddress = <String, String>{};
  for (final device in devices) {
    final hardwareId = device.hardwareId;
    if (hardwareId != null && hardwareId.isNotEmpty) {
      byAddress[device.serialNumber] = hardwareId;
    }
  }

  var filled = 0;
  for (final device in devices) {
    final hardwareId = device.hardwareId;
    if (hardwareId != null && hardwareId.isNotEmpty) continue;
    final known = byAddress[device.serialNumber];
    if (known == null) continue;
    device.hardwareId = known;
    filled++;
  }
  return filled;
}

/// 把「同一台设备因地址变化产生的多条历史记录」合并成一条。
///
/// 只合并有硬件标识的记录；读不到标识的旧记录保持原样，等它下次连上补齐后再合并。
({List<Device> devices, int removed}) mergeHistoryByIdentity(
  List<Device> devices,
) {
  final result = <Device>[];
  final indexByIdentity = <String, int>{};
  var removed = 0;

  for (final device in devices) {
    final hardwareId = device.hardwareId;
    if (hardwareId == null || hardwareId.isEmpty) {
      result.add(device);
      continue;
    }

    final idx = indexByIdentity[hardwareId];
    if (idx == null) {
      indexByIdentity[hardwareId] = result.length;
      result.add(device);
      continue;
    }

    // 保留先创建的那条，地址和时间取更新的
    final keeper = result[idx];
    if ((device.lastSeenAt ?? 0) >= (keeper.lastSeenAt ?? 0)) {
      keeper
        ..serialNumber = device.serialNumber
        ..transportId = device.transportId
        ..lastSeenAt = device.lastSeenAt;
    }
    keeper.customName ??= device.customName;
    removed++;
  }

  return (devices: result, removed: removed);
}

void _updateDbDevices(
  WidgetRef ref,
  List<DeviceInfo> tempConnectedDevices,
) async {
  var dbDevices = await Db.getSavedAdbDevice();
  final now = DateTime.now().millisecondsSinceEpoch;
  bool needUpdate = false;

  for (var onlineDevice in tempConnectedDevices) {
    // 只认真正在线的条目：offline / unauthorized 的占位地址会制造重复记录
    if (onlineDevice.state != DeviceState.device.name) continue;

    // adb server 自动 mDNS 连出来的服务名 transport 不当作可用地址，
    // 否则会把历史记录里的 ip:port 覆盖成服务名（devices() 里已过滤，这里兜底）
    if (ADBUtils.isMdnsTransportSerial(onlineDevice.serialNumber)) continue;

    // 按身份查找：地址变了也能命中同一台设备的旧记录
    var idx = dbDevices.indexWhere((ele) => ele.isSameDevice(onlineDevice));

    if (idx != -1) {
      final saved = dbDevices[idx];
      final changed = saved.serialNumber != onlineDevice.serialNumber ||
          saved.hardwareId != onlineDevice.hardwareId ||
          saved.brand != onlineDevice.brand ||
          saved.marketName != onlineDevice.marketName ||
          saved.model != onlineDevice.model;
      saved
        ..serialNumber = onlineDevice.serialNumber
        ..hardwareId = onlineDevice.hardwareId ?? saved.hardwareId
        ..product = onlineDevice.product
        ..model = onlineDevice.model
        ..device = onlineDevice.device
        ..transportId = onlineDevice.transportId
        ..brand = onlineDevice.brand
        ..marketName = onlineDevice.marketName
        ..lastSeenAt = now;
      // 只有内容真变了才落盘，避免每 10 秒写一次
      if (changed) needUpdate = true;
    } else if (onlineDevice.wifi) {
      var newDevice = Device()
        ..serialNumber = onlineDevice.serialNumber
        ..hardwareId = onlineDevice.hardwareId
        ..product = onlineDevice.product
        ..model = onlineDevice.model
        ..device = onlineDevice.device
        ..transportId = onlineDevice.transportId
        ..brand = onlineDevice.brand
        ..marketName = onlineDevice.marketName
        ..lastSeenAt = now;
      dbDevices.add(newDevice);
      needUpdate = true;
    }
  }

  // 同地址重复的记录先把硬件标识补齐，才能被身份合并带走
  if (propagateHardwareIdByAddress(dbDevices) > 0) needUpdate = true;

  // 历史里可能残留同一台设备的多个地址，合并掉
  final merged = mergeHistoryByIdentity(dbDevices);
  dbDevices = merged.devices;
  if (merged.removed > 0) needUpdate = true;

  // 早期版本把 adb 自动 mDNS 连出来的服务名当地址存进了历史，这类记录
  // 的 serialNumber 不是可用地址（connect 会失败），也没法按身份合并，直接清掉
  final validDevices = dbDevices
      .where((ele) => !ADBUtils.isMdnsTransportSerial(ele.serialNumber))
      .toList();
  if (validDevices.length != dbDevices.length) {
    debugPrint('已清理 ${dbDevices.length - validDevices.length} 条 mDNS 服务名记录');
    dbDevices = validDevices;
    needUpdate = true;
  }

  if (!needUpdate) return;
  await Db.saveAdbDevice(dbDevices);
  final notifier = ref.read(deviceListNotifierProvider);
  notifier.setHistoryDevices(dbDevices);
  // 重新从数据库读出的设备会丢掉内存里的名称，这里再套一次镜像
  notifier.applyAliases(await Db.getDeviceAliases());

  if (merged.removed > 0) {
    debugPrint('已合并 ${merged.removed} 条重复的设备地址记录');
    final context = ref.context;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已合并 ${merged.removed} 条重复的设备记录')),
      );
    }
  }
}
