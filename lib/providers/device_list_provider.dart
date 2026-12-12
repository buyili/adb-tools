import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/utils/adb_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/device.dart';

class DeviceListNotifier extends ChangeNotifier {
  List<DeviceInfo> historyDevices = [];
  List<DeviceInfo> connectedDevices = [];
  List<DeviceInfo> allDevices = [];

  void setHistoryDevices(List<Device> devices) {
    if (devices.isEmpty) {
      historyDevices = [];
    } else {
      historyDevices = (devices[0] is DeviceInfo)
          ? devices as List<DeviceInfo>
          : devices.map((device) => DeviceInfo.fromDevice(device)).toList();
    }
    allDevices = merge(connectedDevices, historyDevices);
    notifyListeners();
  }

  void setConnectedDevices(List<DeviceInfo> devices) {
    connectedDevices = devices;
    allDevices = merge(connectedDevices, historyDevices);
    notifyListeners();
  }

  void addHistoryDevice(Device device) {
    device is DeviceInfo
        ? historyDevices.add(device)
        : historyDevices.add(DeviceInfo.fromDevice(device));
    allDevices = merge(connectedDevices, historyDevices);
    notifyListeners();
  }

  void removeHistoryDeviceById(String serialNumber) {
    historyDevices.removeWhere((device) => device.serialNumber == serialNumber);
    allDevices = merge(connectedDevices, historyDevices);
    notifyListeners();
  }

  /// 把本机镜像里的自定义名称套到已连接 / 历史设备上，并重新合并列表。
  ///
  /// 以 [aliases] 为准：镜像里没有该设备就清空自定义名称，回退显示设备真实名称。
  void applyAliases(Map<String, String> aliases) {
    for (final device in [...connectedDevices, ...historyDevices]) {
      final alias = aliases[device.serialNumber]?.trim();
      device.customName = (alias == null || alias.isEmpty) ? null : alias;
    }
    allDevices = merge(connectedDevices, historyDevices);
    notifyListeners();
  }
}

List<DeviceInfo> merge(
  List<DeviceInfo> connectedDeviceInfos,
  List<DeviceInfo> historyDeviceInfos,
) {
  var tempC = connectedDeviceInfos.map((item) => item.clone()).toList();
  var tempH = historyDeviceInfos.map((item) => item.clone()).toList();

  var connectedTitle = DeviceInfo()
    ..isTitle = true
    ..name = 'Connected devices: ${tempC.length}';
  var previouslyTitle = DeviceInfo()
    ..isTitle = true
    ..name = 'Previously connected devices: ${tempH.length}';

  if (historyDeviceInfos.isEmpty && connectedDeviceInfos.isEmpty) {
    return [connectedTitle, previouslyTitle];
  }

  if (tempC.isNotEmpty && tempH.isNotEmpty) {
    for (var connedItem in tempC) {
      var idx = tempH.indexWhere(
          (device) => device.serialNumber == connedItem.serialNumber);
      if (idx == -1) continue;
      tempH.removeAt(idx);
    }
  }

  return [connectedTitle] + tempC + [previouslyTitle] + tempH;
}

final deviceListNotifierProvider =
    ChangeNotifierProvider<DeviceListNotifier>((ref) {
  return DeviceListNotifier();
});

final selectedDeviceProvider = StateProvider<DeviceInfo?>((ref) {
  return null;
});

void refreshDeviceList(WidgetRef ref, {bool printOutput = true}) async {
  final deviceListNotifier = ref.read(deviceListNotifierProvider);
  List<DeviceInfo> tempConnectedDevices =
      await ADBUtils.devices(printOutput: printOutput);

  // 对已连接的设备获取友好的品牌和型号名称
  await _enrichDeviceNames(tempConnectedDevices);

  // 套用自定义名称（手机端为准，本机镜像兜底）
  await _applyDeviceAliases(tempConnectedDevices);

  deviceListNotifier.setConnectedDevices(tempConnectedDevices);

  var selectedDevice = ref.read(selectedDeviceProvider);
  if (selectedDevice != null) {
    var idx = tempConnectedDevices
        .indexWhere((ele) => ele.serialNumber == selectedDevice.serialNumber);
    ref.read(selectedDeviceProvider.notifier).state =
        idx != -1 ? tempConnectedDevices[idx] : null;
  }

  // 历史设备（含离线设备）也走本机镜像
  deviceListNotifier.applyAliases(await Db.getDeviceAliases());

  _updateDbDevices(ref, tempConnectedDevices);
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
    final cached = aliases[device.serialNumber]?.trim();
    device.customName = (cached == null || cached.isEmpty) ? null : cached;
  }

  final pending = await Db.getPendingAliasSync();

  // 2. 在线设备：补写待同步名称，再探测一次手机端保存的名称
  for (final device in devices.where((device) => device.connected)) {
    final serial = device.serialNumber;

    if (pending.containsKey(serial)) {
      final pendingName = pending[serial] ?? '';
      final pushed = await ADBUtils.setDeviceAlias(serial, pendingName);
      if (pushed) {
        await Db.removePendingAliasSync(serial);
        pending.remove(serial);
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
      await Db.setDeviceAlias(serial, name, synced: true);
      aliases[serial] = name;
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
        return (
          device: device,
          brand: brand,
          marketName: marketName,
          modelName: modelName,
        );
      } catch (e) {
        return (device: device, brand: null, marketName: null, modelName: null);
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
  }
}

void _updateDbDevices(
  WidgetRef ref,
  List<DeviceInfo> tempConnectedDevices,
) async {
  if (tempConnectedDevices.isEmpty) return;
  var dbDevices = await Db.getSavedAdbDevice();
  bool needUpdate = false;
  for (var onlineDevice in tempConnectedDevices) {
    var idx = dbDevices
        .indexWhere((ele) => ele.serialNumber == onlineDevice.serialNumber);

    if (idx != -1) {
      dbDevices[idx]
        ..serialNumber = onlineDevice.serialNumber
        ..product = onlineDevice.product
        ..model = onlineDevice.model
        ..device = onlineDevice.device
        ..transportId = onlineDevice.transportId
        ..brand = onlineDevice.brand
        ..marketName = onlineDevice.marketName;
      needUpdate = true;
    } else if (onlineDevice.wifi) {
      var newDevice = Device()
        ..serialNumber = onlineDevice.serialNumber
        ..product = onlineDevice.product
        ..model = onlineDevice.model
        ..device = onlineDevice.device
        ..transportId = onlineDevice.transportId
        ..brand = onlineDevice.brand
        ..marketName = onlineDevice.marketName;
      dbDevices.add(newDevice);
      needUpdate = true;
    }
  }
  if (!needUpdate) return;
  Db.saveAdbDevice(dbDevices);
  final notifier = ref.read(deviceListNotifierProvider);
  notifier.setHistoryDevices(dbDevices);
  // 重新从数据库读出的设备会丢掉内存里的名称，这里再套一次镜像
  notifier.applyAliases(await Db.getDeviceAliases());
}
