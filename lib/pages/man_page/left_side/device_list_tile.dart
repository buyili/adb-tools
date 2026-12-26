import 'package:adb_tools/components/copyable_text.dart';
import 'package:adb_tools/models/device.dart';
import 'package:adb_tools/models/scrcpy_related/scrcpy_config.dart';
import 'package:adb_tools/providers/config_provider.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:adb_tools/utils/adb_utils.dart';
import 'package:adb_tools/utils/device_name.dart';
import 'package:adb_tools/utils/scrspy_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class DeviceListTile extends ConsumerWidget {
  final DeviceInfo device;
  final Function()? onTap;
  final Function()? onOpenTcpipPort;

  /// adbd 切回 USB 模式（关闭 TCP/IP 监听）
  final Function()? onCloseTcpipPort;

  final Function()? onConnect;
  final Function()? onDisconnect;
  final Function()? onDelete;
  final Function()? onGetIpAndConnect;
  final Function()? onStartShizuku;
  final Function()? onStartBrevent;
  final Function()? onRename;
  final Function()? onClearAlias;

  /// 把这条记录的地址回填到顶部输入框
  final Function()? onFillAddress;
  final bool isSelected;

  const DeviceListTile({
    super.key,
    required this.device,
    this.onTap,
    this.onOpenTcpipPort,
    this.onCloseTcpipPort,
    required this.onConnect,
    required this.onDisconnect,
    required this.onDelete,
    this.isSelected = false,
    this.onGetIpAndConnect,
    this.onStartShizuku,
    this.onStartBrevent,
    this.onRename,
    this.onClearAlias,
    this.onFillAddress,
  });

  void _onStartScrcpy(WidgetRef ref) {
    final ScrcpyConfig config = ref.read(configScreenConfig)!;
    ScrcpyUtils.start(device.serialNumber, config);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    var colorScheme = Theme.of(context).colorScheme;
    var border =
        Border(bottom: BorderSide(color: colorScheme.outlineVariant, width: 1));
    var normalBoxDecoration = BoxDecoration(
      border: border,
      color: isSelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.8)
          : null,
    );

    var disconnectedBoxDecoration = BoxDecoration(
      border: border,
      color: null,
    );

    var selectedBoxDecoration = BoxDecoration(
      border: Border(bottom: BorderSide(color: colorScheme.outline, width: 1)),
      color: colorScheme.primary.withValues(alpha: 0.2),
    );

    Icon renderLeadingIcon() {
      // mDNS 发现的设备：还没连上，但已经在局域网里找到了
      if (device.state == mdnsDeviceState) {
        return const Icon(Icons.wifi_find);
      }
      if (device.connected) {
        return device.wifi
            ? const Icon(
                Icons.wifi,
              )
            : const Icon(Icons.usb);
      }
      return const Icon(Icons.wifi_off);
    }

    return MouseRegion(
      cursor: device.connected ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        onTap: () {
          if (device.connected) {
            onTap!();
          }
        },
        child: Container(
          padding: const EdgeInsets.all(8.0),
          decoration: device.connected
              ? (isSelected ? selectedBoxDecoration : normalBoxDecoration)
              : disconnectedBoxDecoration,
          child: Row(
            children: [
              // icon
              renderLeadingIcon(),
              const SizedBox(
                width: 8,
              ),

              // serial number
              Expanded(child: TileTitle(device: device)),

              // Open TCP/IP + Connect over Wi-Fi：两个按钮都给所有已连接设备。
              // Wi-Fi 连着的时候也可能要重新 tcpip（换端口 / adbd 重启后重新监听），
              // 或者按 5555 再连一条；USB 行维持原样，未连接也能先开端口再切 Wi-Fi。
              if (device.connected || !device.wifi) ...[
                IconButton.outlined(
                  onPressed: onOpenTcpipPort,
                  tooltip: 'Open TCP/IP',
                  icon: const Icon(Icons.lan, size: 20),
                ),

                const SizedBox(width: 8),

                // button to connect
                IconButton.outlined(
                  onPressed: onGetIpAndConnect,
                  tooltip: 'Connect over Wi-Fi',
                  icon: const Icon(Icons.wifi),
                  color: colorScheme.primary,
                ),

                const SizedBox(width: 8),
              ],

              if (device.connected) ...[
                // button to start scrcpy
                IconButton.outlined(
                  onPressed: () {
                    _onStartScrcpy(ref);
                  },
                  tooltip: 'Start scrcpy',
                  icon: const Icon(Icons.display_settings),
                ),

                const SizedBox(width: 8),
              ],

              if (device.wifi) ...[
                if (!device.connected) ...[
                  // button to connect
                  IconButton.filled(
                    onPressed: onConnect,
                    tooltip: 'Connect',
                    icon: const Icon(Icons.link),
                  ),

                  const SizedBox(width: 8),
                ],
                if (device.connected ||
                    DeviceState.offline.name == device.state) ...[
                  // button to disconnect
                  IconButton.outlined(
                    onPressed: onDisconnect,
                    tooltip: 'Disconnect',
                    icon: const Icon(
                      Icons.link_off,
                      color: Colors.red,
                    ),
                  ),

                  const SizedBox(width: 8),
                ]
              ],

              // 地址回填：把历史 / mDNS 记录里的 ip:port 抄到顶部输入框，
              // 改端口或换地址重连时不用手抄。不挂在 isHistory 上——
              // mDNS 发现的行不是历史记录，但它同样只有一个 ip:port 可抄。
              if (onFillAddress != null &&
                  ADBUtils.splitHostPort(device.serialNumber) != null) ...[
                IconButton.outlined(
                  onPressed: onFillAddress,
                  tooltip: '填入顶部输入框',
                  icon: const Icon(Icons.north_east, size: 20),
                ),
                const SizedBox(width: 8),
              ],

              if (device.isHistory) ...[
                // button to delete history
                IconButton.outlined(
                  onPressed: onDelete,
                  tooltip: 'Delete history record',
                  icon: const Icon(
                    Icons.delete,
                    color: Colors.red,
                  ),
                ),
              ],

              // 更多操作（重命名 / Shizuku / 黑域）
              const SizedBox(width: 4),
              PopupMenuButton<String>(
                tooltip: '更多',
                icon: const Icon(Icons.more_vert),
                padding: EdgeInsets.zero,
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'rename',
                    child: ListTile(
                      leading: Icon(Icons.edit),
                      title: Text('Rename Device'),
                    ),
                  ),
                  if (hasCustomName(device))
                    const PopupMenuItem(
                      value: 'clear-alias',
                      child: ListTile(
                        leading: Icon(Icons.clear),
                        title: Text('Clear Custom Name'),
                      ),
                    ),
                  if (device.connected) ...[
                    const PopupMenuItem(
                      value: 'shizuku',
                      child: ListTile(
                        leading: Icon(Icons.security),
                        title: Text('Start Shizuku'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'brevent',
                      child: ListTile(
                        leading: Icon(Icons.block),
                        title: Text('Start 黑域'),
                      ),
                    ),
                    // 和行内 Open TCP/IP 成对：adbd 退回 USB 模式，
                    // Wi-Fi 行执行后会掉线，这里不拦，靠 Toast 说明后果
                    const PopupMenuItem(
                      value: 'close-tcpip',
                      child: ListTile(
                        leading: Icon(Icons.usb),
                        title: Text('Close TCP/IP'),
                      ),
                    ),
                  ],
                ],
                onSelected: (value) {
                  switch (value) {
                    case 'rename':
                      onRename?.call();
                      break;
                    case 'clear-alias':
                      onClearAlias?.call();
                      break;
                    case 'shizuku':
                      onStartShizuku?.call();
                      break;
                    case 'brevent':
                      onStartBrevent?.call();
                      break;
                    case 'close-tcpip':
                      onCloseTcpipPort?.call();
                      break;
                  }
                },
              )
            ],
          ),
        ),
      ),
    );
  }
}

class TileTitle extends StatelessWidget {
  final DeviceInfo device;

  const TileTitle({super.key, required this.device});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final displayName = deviceDisplayName(device);
    final realName = deviceRealName(device);
    // 用了自定义名称时，把设备真实型号用灰色小字挂在后面，方便对照
    final showRealName = hasCustomName(device) && realName.isNotEmpty;
    final instanceName = device.mdnsServiceName?.trim() ?? '';

    return Row(
      children: [
        // 第一列：地址（mDNS 行在地址下方补一行服务实例名）
        SizedBox(
          width: 160,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CopyableText(device.serialNumber),
              if (instanceName.isNotEmpty)
                Text(
                  instanceName,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.1,
                    color:
                        colorScheme.onSurfaceVariant.withValues(alpha: 0.72),
                  ),
                ),
            ],
          ),
        ),
        Flexible(
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontWeight: FontWeight.w500),
            child: CopyableText(displayName),
          ),
        ),
        if (showRealName) ...[
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              realName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.1,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.72),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
