import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/models/device.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../components/divide_title.dart';
import '../../../utils/adb_utils.dart';
import '../../../utils/device_name.dart';
import 'device_list_tile.dart';

class DeviceList extends ConsumerStatefulWidget {
  final Function(DeviceInfo) onGetIpAndConnect;

  /// 连接失败时引导用户去配对（无线调试场景）
  final Function(String ip)? onPair;

  const DeviceList({
    super.key,
    required this.onGetIpAndConnect,
    this.onPair,
  });

  @override
  ConsumerState<DeviceList> createState() => _DeviceListState();
}

class _DeviceListState extends ConsumerState<DeviceList> {
  // open port for use adb over Wi-Fi
  void onOpenTcpipPort(DeviceInfo device) async {
    await ADBUtils.openTcpipPort(device.serialNumber);
  }

  // start shizuku
  void _onStartShizuku(DeviceInfo device) async {
    final info = await ADBUtils.getShizukuPackageInfo(device.serialNumber);
    if (int.parse(info.versionCode) < 1086) {
      ADBUtils.startShizuku(device.serialNumber);
      return;
    }
    ADBUtils.startShizuku2(device.serialNumber, info);
  }

  // start brevent (黑域)
  void _onStartBrevent(DeviceInfo device) async {
    ADBUtils.startBrevent(device.serialNumber);
  }

  void _onSelect(DeviceInfo device) {
    var selectedDevice = ref.read(selectedDeviceProvider);
    if (selectedDevice == null) {
      ref.read(selectedDeviceProvider.notifier).state = device;
      return;
    }
    ref.read(selectedDeviceProvider.notifier).state =
        selectedDevice.serialNumber == device.serialNumber ? null : device;
  }

  // connect to device by host and port
  void _onConnect(DeviceInfo device) async {
    final success = await ADBUtils.connect(device.serialNumber);
    await refreshDeviceList(ref);
    if (success || !mounted) return;

    // 无线调试的连接端口要先配对，连不上时直接把用户引到配对入口
    final ip = device.serialNumber.split(':').first;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('无法连接 ${device.serialNumber}'),
        action: widget.onPair == null
            ? null
            : SnackBarAction(
                label: '去配对',
                onPressed: () => widget.onPair!(ip),
              ),
      ),
    );
  }

  // disconnect device on TCP/IP
  void _onDisconnect(DeviceInfo device) async {
    var success = await ADBUtils.disconnect(device.serialNumber);
    if (success &&
        device.serialNumber ==
            ref.watch(selectedDeviceProvider)?.serialNumber) {
      ref.read(selectedDeviceProvider.notifier).state = null;
    }
    refreshDeviceList(ref);
  }

  // delete device from isar
  void _onDelete(Device device) {
    showDeleteDialog(
      context,
      'Delete Device',
      'Are you sure you want to delete ${deviceDisplayName(device)}?',
      () {
        final deviceListNotifier = ref.read(deviceListNotifierProvider);
        deviceListNotifier.removeHistoryDevice(device);
        Db.saveAdbDevice(deviceListNotifier.historyDevices);
        // 自定义名称不随历史记录删除，设备重新连接后仍可显示
      },
    );
  }

  // 修改设备自定义名称
  void _onRename(DeviceInfo device) {
    showRenameDeviceDialog(
      context,
      device: device,
      onSubmit: (name) => _applyCustomName(device, name),
    );
  }

  // 清除设备自定义名称，恢复显示设备名称
  void _onClearAlias(DeviceInfo device) {
    _applyCustomName(device, '');
  }

  /// 保存自定义名称：先写手机端（在线时），再落本机镜像。
  Future<void> _applyCustomName(DeviceInfo device, String name) async {
    final trimmed = name.trim();

    var synced = false;
    if (device.connected) {
      synced = await ADBUtils.setDeviceAlias(device.serialNumber, trimmed);
    }
    await Db.setDeviceAlias(device.identityKey, trimmed, synced: synced);

    device.customName = trimmed.isEmpty ? null : trimmed;
    ref
        .read(deviceListNotifierProvider)
        .applyAliases(await Db.getDeviceAliases());

    if (!mounted) return;

    final String message;
    if (trimmed.isEmpty) {
      message = synced
          ? 'Custom name cleared.'
          : 'Custom name cleared locally, it will sync when the device is online.';
    } else {
      message = synced
          ? 'Custom name saved to device.'
          : 'Custom name saved locally, it will sync when the device is online.';
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    List<DeviceInfo> devices = ref.watch(deviceListNotifierProvider).allDevices;
    DeviceInfo? selectedDevice = ref.watch(selectedDeviceProvider);

    return ListView.builder(
      itemCount: devices.length,
      itemBuilder: (context, index) {
        var deviceItem = devices[index];

        // 如果是标题，返回DevideTitle
        if (deviceItem.isTitle) {
          return DivideTitle(
            title: deviceItem.name!,
          );
        }

        // 是否被选中
        var isSelected = selectedDevice != null &&
            selectedDevice.serialNumber == deviceItem.serialNumber;
        return DeviceListTile(
          device: deviceItem,
          isSelected: isSelected,
          onTap: () {
            _onSelect(deviceItem);
          },
          onOpenTcpipPort: () {
            onOpenTcpipPort(deviceItem);
          },
          onConnect: () {
            _onConnect(deviceItem);
          },
          onDisconnect: () {
            _onDisconnect(deviceItem);
          },
          onDelete: () {
            _onDelete(deviceItem);
          },
          onGetIpAndConnect: () {
            widget.onGetIpAndConnect(deviceItem);
          },
          onStartShizuku: () {
            _onStartShizuku(deviceItem);
          },
          onStartBrevent: () {
            _onStartBrevent(deviceItem);
          },
          onRename: () {
            _onRename(deviceItem);
          },
          onClearAlias: () {
            _onClearAlias(deviceItem);
          },
        );
      },
    );
  }
}

Future<dynamic> showDeleteDialog(
  BuildContext context,
  String title,
  String message,
  void Function()? onPressed,
) {
  return showDialog(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
            },
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              onPressed!();
              Navigator.of(context).pop();
            },
            child: const Text('Delete'),
          ),
        ],
      );
    },
  );
}

/// 修改设备名称的对话框。
///
/// 输入框预填优先级：自定义名称 > 设备名称（品牌 + 市场名 / 型号）> 序列号
Future<void> showRenameDeviceDialog(
  BuildContext context, {
  required DeviceInfo device,
  required void Function(String name) onSubmit,
}) async {
  final controller =
      TextEditingController(text: deviceNameInputInitialValue(device));
  final realName = deviceRealName(device);
  final hadCustomName = hasCustomName(device);
  final colorScheme = Theme.of(context).colorScheme;

  await showDialog<void>(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: const Text('Rename Device'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              device.serialNumber,
              style:
                  TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLength: 32,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'Display name',
                hintText: realName.isEmpty ? device.serialNumber : realName,
                helperText: hadCustomName
                    ? 'Current custom name'
                    : 'Current device name',
                border: const OutlineInputBorder(),
              ),
              onSubmitted: (value) {
                Navigator.of(context).pop();
                onSubmit(value);
              },
            ),
            Text(
              'Leave it empty to restore the device name.',
              style:
                  TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
            },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final name = controller.text;
              Navigator.of(context).pop();
              onSubmit(name);
            },
            child: const Text('Save'),
          ),
        ],
      );
    },
  );

  controller.dispose();
}
