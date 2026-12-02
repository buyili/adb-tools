import 'dart:async';

import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/pages/man_page/left_side.dart';
import 'package:adb_tools/pages/man_page/right_side.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:adb_tools/utils/dialog_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

class MainPage extends ConsumerStatefulWidget {
  const MainPage({super.key});

  @override
  ConsumerState<MainPage> createState() => _MainPageState();
}

class _MainPageState extends ConsumerState<MainPage> {
  @override
  void initState() {
    _init();

    DialogUtils.init(context);

    // execute method after current widget build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      refreshDeviceList(ref, printOutput: false);

      Timer.periodic(const Duration(seconds: 10), (timer) {
        refreshDeviceList(ref, printOutput: false);
      });
    });
    super.initState();
  }

  Future<void> _init() async {
    var dbDevices = await Db.getSavedAdbDevice();
    ref.read(deviceListNotifierProvider).setHistoryDevices(dbDevices);
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      child: Scaffold(
        body: Container(
          padding: const EdgeInsets.all(12.0),
          child: Stack(
            children: [
              const Row(
                children: [
                  Flexible(
                    flex: 8,
                    child: LeftSide(),
                  ),
                  SizedBox(width: 16.0),
                  // right side
                  Flexible(
                    flex: 5,
                    child: RightSideWidget(),
                  ),
                ],
              ),
              // 右下角版本号，点击弹出 AboutDialog
              Positioned(
                right: 8,
                bottom: 4,
                child: _VersionChip(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 右下角显示版本号，点击弹出 AboutDialog。
class _VersionChip extends StatefulWidget {
  @override
  State<_VersionChip> createState() => _VersionChipState();
}

class _VersionChipState extends State<_VersionChip> {
  late final Future<PackageInfo> _future;

  @override
  void initState() {
    super.initState();
    _future = PackageInfo.fromPlatform();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outline;
    return FutureBuilder<PackageInfo>(
      future: _future,
      builder: (context, snapshot) {
        final v = snapshot.data?.version ?? '…';
        return InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => showAboutDialog(
            context: context,
            applicationName: 'ADB Tools',
            applicationVersion: v,
            applicationLegalese: '© ${DateTime.now().year}',
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              'v$v',
              style: TextStyle(fontSize: 11, color: color),
            ),
          ),
        );
      },
    );
  }
}
