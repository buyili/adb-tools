import 'package:adb_tools/components/copyable_text.dart';
import 'package:adb_tools/models/device.dart';
import 'package:adb_tools/models/scrcpy_related/scrcpy_config.dart';
import 'package:adb_tools/providers/config_provider.dart';
import 'package:adb_tools/utils/scrspy_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class DeviceListTile extends ConsumerWidget {
  final DeviceInfo device;
  final Function()? onTap;
  final Function()? onOpenTcpipPort;
  final Function()? onConnect;
  final Function()? onDisconnect;
  final Function()? onDelete;
  final Function()? onGetIpAndConnect;
  final Function()? onStartShizuku;
  final Function()? onStartBrevent;
  final bool isSelected;

  const DeviceListTile({
    super.key,
    required this.device,
    this.onTap,
    this.onOpenTcpipPort,
    required this.onConnect,
    required this.onDisconnect,
    required this.onDelete,
    this.isSelected = false,
    this.onGetIpAndConnect,
    this.onStartShizuku,
    this.onStartBrevent,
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

              if (!device.wifi) ...[
                OutlinedButton(
                  onPressed: onOpenTcpipPort,
                  child: const Text('Open TCP/IP'),
                ),

                const SizedBox(width: 8),

                // button to connect
                IconButton.outlined(
                  onPressed: onGetIpAndConnect,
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
                  icon: const Icon(Icons.display_settings),
                ),

                const SizedBox(width: 8),
              ],

              if (device.wifi) ...[
                if (!device.connected) ...[
                  // button to connect
                  IconButton.filled(
                    onPressed: onConnect,
                    icon: const Icon(Icons.link),
                  ),

                  const SizedBox(width: 8),
                ],
                if (device.connected ||
                    DeviceState.offline.name == device.state) ...[
                  // button to disconnect
                  IconButton.outlined(
                    onPressed: onDisconnect,
                    icon: const Icon(
                      Icons.link_off,
                      color: Colors.red,
                    ),
                  ),

                  const SizedBox(width: 8),
                ]
              ],

              if (device.isHistory) ...[
                // button to delete history
                IconButton.outlined(
                  onPressed: onDelete,
                  icon: const Icon(
                    Icons.delete,
                    color: Colors.red,
                  ),
                ),
              ],

              // 更多操作（Shizuku / 黑域）
              if (device.connected) ...[
                const SizedBox(width: 4),
                PopupMenuButton<String>(
                  tooltip: '更多',
                  icon: const Icon(Icons.more_vert),
                  padding: EdgeInsets.zero,
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'shizuku',
                      child: ListTile(
                        leading: Icon(Icons.security),
                        title: Text('Start Shizuku'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'brevent',
                      child: ListTile(
                        leading: Icon(Icons.block),
                        title: Text('Start 黑域'),
                      ),
                    ),
                  ],
                  onSelected: (value) {
                    switch (value) {
                      case 'shizuku':
                        onStartShizuku?.call();
                        break;
                      case 'brevent':
                        onStartBrevent?.call();
                        break;
                    }
                  },
                ),
              ]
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

  /// 构建友好的设备型号名称
  /// 优先显示 brand + marketName（如 "Xiaomi Redmi K40S"），
  /// 智能避免 brand 与 marketName/model 重复，
  /// 逐层回退：brand+model → marketName → model → product-model
  String _buildDeviceName() {
    final brand = device.brand;
    final marketName = device.marketName;
    final model = device.model;
    final product = device.product;

    // 1. brand + marketName（最佳组合）
    if (brand != null &&
        brand.isNotEmpty &&
        marketName != null &&
        marketName.isNotEmpty) {
      // 避免重复（如 marketName 已包含 brand）
      if (marketName.toLowerCase().startsWith(brand.toLowerCase())) {
        return marketName;
      }
      return '$brand $marketName';
    }

    // 2. brand + model
    if (brand != null && brand.isNotEmpty && model != null && model.isNotEmpty) {
      if (model.toLowerCase().startsWith(brand.toLowerCase())) {
        return model;
      }
      return '$brand $model';
    }

    // 3. 单独 marketName
    if (marketName != null && marketName.isNotEmpty) {
      return marketName;
    }

    // 4. 单独 model
    if (model != null && model.isNotEmpty) {
      return model;
    }

    // 5. 回退到 product-model 格式
    if (product != null && product.isNotEmpty) {
      return model != null && model.isNotEmpty ? '$product-$model' : product;
    }

    return '';
  }

  @override
  Widget build(BuildContext context) {
    var deviceName = _buildDeviceName();
    return Row(
      children: [
        SizedBox(
          width: 160,
          child: CopyableText(device.serialNumber),
        ),
        CopyableText(deviceName)
      ],
    );
  }
}
