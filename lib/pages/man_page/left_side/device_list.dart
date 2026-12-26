import 'dart:async';

import 'package:adb_tools/components/app_toast.dart';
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

  /// 把设备行的地址回填到顶部输入框
  final Function(DeviceInfo)? onFillAddress;

  /// 连接失败时引导用户去配对（无线调试场景）
  final Function(String ip)? onPair;

  const DeviceList({
    super.key,
    required this.onGetIpAndConnect,
    this.onFillAddress,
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

  // 关闭 TCP/IP：adbd 退回 USB 模式。
  // 不弹确认框，直接执行——Wi-Fi 行会当场掉线，用 Toast 说明后果和恢复方式。
  Future<void> _onCloseTcpipPort(DeviceInfo device) async {
    final result = await ADBUtils.closeTcpipPort(device.serialNumber);
    if (!mounted) return;

    if (!result.ok) {
      AppToast.error('关闭 TCP/IP 失败', description: result.error);
      refreshDeviceList(ref);
      return;
    }

    // Wi-Fi 行关掉 tcpip 后这条 ip:port 就不存在了，顺手清掉选中态；
    // USB 行的 serial 不变，选中态保持原样
    if (device.wifi &&
        device.serialNumber ==
            ref.read(selectedDeviceProvider)?.serialNumber) {
      ref.read(selectedDeviceProvider.notifier).state = null;
    }

    if (device.wifi) {
      AppToast.info(
        '已关闭 TCP/IP，无线连接已断开',
        description: '${device.serialNumber} 已回到 USB 模式；要重新开端口请接 USB 后点 Open TCP/IP',
      );
    } else {
      AppToast.success(
        '已关闭 TCP/IP',
        description: '${device.serialNumber} 已回到 USB 模式',
      );
    }
    refreshDeviceList(ref);
  }

  // start shizuku
  void _onStartShizuku(DeviceInfo device) async {
    final started = await ADBUtils.startShizukuAuto(device.serialNumber);
    if (started || !mounted) return;
    AppToast.warning(
      '没读到 Shizuku',
      description: '先确认手机上已安装并授权 Shizuku。',
    );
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
    final onPair = widget.onPair;
    AppToast.error(
      '无法连接设备',
      description: device.serialNumber,
      actionLabel: onPair == null ? null : '去配对',
      onAction: onPair == null ? null : () => onPair(ip),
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

    final offlineHint = synced ? null : '设备离线，联网后自动同步到手机。';
    if (trimmed.isEmpty) {
      if (synced) {
        AppToast.success('已清除自定义名称');
      } else {
        AppToast.info('已清除自定义名称（仅本机）', description: offlineHint);
      }
    } else {
      if (synced) {
        AppToast.success('已保存自定义名称');
      } else {
        AppToast.info('已保存自定义名称（仅本机）', description: offlineHint);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final notifier = ref.watch(deviceListNotifierProvider);
    List<DeviceInfo> devices = notifier.allDevices;
    DeviceInfo? selectedDevice = ref.watch(selectedDeviceProvider);

    return ListView.builder(
      itemCount: devices.length,
      itemBuilder: (context, index) {
        var deviceItem = devices[index];

        // 如果是标题，返回DevideTitle
        if (deviceItem.isTitle) {
          return DivideTitle(
            title: deviceItem.name!,
            // mDNS 分区常驻，右侧挂扫描状态 + 手动扫描按钮
            trailing: deviceItem.state == mdnsDeviceState
                ? _MdnsStatusBadge(
                    status: notifier.mdnsStatus,
                    onRefresh: () => scanMdnsNow(ref),
                  )
                : null,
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
          onCloseTcpipPort: () {
            _onCloseTcpipPort(deviceItem);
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
          onFillAddress: widget.onFillAddress == null
              ? null
              : () {
                  widget.onFillAddress!(deviceItem);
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

/// mDNS 分区标题右侧的状态徽标：小圆点/转圈 + 12px 文案 + 手动扫描按钮。
///
/// 「No devices」和「Error」是两种不同的失败：前者是扫通了没有设备，
/// 后者是这台 adb 根本跑不了 mdns，原因放在 tooltip 里。
class _MdnsStatusBadge extends StatefulWidget {
  final MdnsScanStatus status;
  final VoidCallback onRefresh;

  const _MdnsStatusBadge({required this.status, required this.onRefresh});

  @override
  State<_MdnsStatusBadge> createState() => _MdnsStatusBadgeState();
}

class _MdnsStatusBadgeState extends State<_MdnsStatusBadge> {
  /// 秒级计时器：只为让「Updated Ns ago」自己往前跳，
  /// status.age 本身就是实时算的，缺的正是每秒一次的重建
  Timer? _ticker;

  MdnsScanStatus get _status => widget.status;

  /// 只有扫完的状态（ok / empty）才需要走秒，其他状态不空转
  bool get _needsTick =>
      _status.state == MdnsScanState.ok ||
      _status.state == MdnsScanState.empty;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant _MdnsStatusBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _syncTicker() {
    if (_needsTick && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!_needsTick && _ticker != null) {
      _ticker!.cancel();
      _ticker = null;
    }
  }

  String get _label {
    switch (_status.state) {
      case MdnsScanState.idle:
        return 'Not scanned';
      case MdnsScanState.scanning:
        return 'Scanning…';
      case MdnsScanState.ok:
        // 条数已经写在左边标题里，这里只显示「上次扫完多久之前」，
        // 避免出现标题 0 条、徽标却说 N found 的对不上
        final age = _status.age;
        return age == null ? 'Up to date' : 'Updated ${_agoShort(age)}';
      case MdnsScanState.empty:
        return 'No devices';
      case MdnsScanState.failed:
        return 'Error';
    }
  }


  static String _agoShort(Duration age) {
    if (age.inSeconds < 60) return '${age.inSeconds}s ago';
    if (age.inMinutes < 60) return '${age.inMinutes}m ago';
    return '${age.inHours}h ago';
  }

  String get _tooltip {
    switch (_status.state) {
      case MdnsScanState.idle:
        return 'mDNS 还没有扫描过';
      case MdnsScanState.scanning:
        return '正在扫描局域网内的无线调试设备…';
      case MdnsScanState.ok:
      case MdnsScanState.empty:
        final age = _status.age;
        final duration = _status.duration;
        return [
          '扫描成功，发现 ${_status.found} 条广播（已连接的设备不会列在这里）',
          if (age != null) '上次扫描：${_agoText(age)}',
          if (duration != null) '耗时 ${duration.inMilliseconds} ms',
          '自动扫描间隔 30 秒，也可点右侧按钮立即扫描',
        ].join('\n');
      case MdnsScanState.failed:
        return 'mDNS 扫描失败\n${_status.error ?? '未知错误'}';
    }
  }

  static String _agoText(Duration age) {
    if (age.inSeconds < 60) return '${age.inSeconds} 秒前';
    if (age.inMinutes < 60) return '${age.inMinutes} 分钟前';
    return '${age.inHours} 小时前';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final failed = _status.state == MdnsScanState.failed;
    final scanning = _status.state == MdnsScanState.scanning;

    final color = failed
        ? colorScheme.error.withValues(alpha: 0.8)
        : colorScheme.onSurfaceVariant.withValues(alpha: 0.72);

    return Tooltip(
      message: _tooltip,
      waitDuration: const Duration(milliseconds: 400),
      // 和标题钉成同一个高度，两边盒子等高才谈得上居中
      child: SizedBox(
        height: kSectionTitleHeight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (scanning)
              SizedBox(
                width: 11,
                height: 11,
                child: CircularProgressIndicator(strokeWidth: 1.6, color: color),
              )
            else
              Icon(
                failed ? Icons.error_outline : Icons.wifi_find,
                size: 12,
                color: color,
              ),
            const SizedBox(width: 4),
            Text(
              _label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                // 行盒按字号本身算，不再用 1.1 的额外留白
                height: 1.0,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
            // 不用 IconButton：它自带的最小点击区和内部留白会把整行撑高、
            // 内容也偏下，这里用固定 padding 自己控制盒子
            Tooltip(
              message: '立即扫描 mDNS',
              child: MouseRegion(
                cursor: scanning
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: scanning ? null : widget.onRefresh,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.refresh,
                      size: 14,
                      color: scanning ? color.withValues(alpha: 0.4) : color,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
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
