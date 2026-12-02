import 'dart:async';
import 'dart:io';

import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/pages/man_page/left_side.dart';
import 'package:adb_tools/pages/man_page/right_side.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:adb_tools/utils/changelog.dart';
import 'package:adb_tools/utils/dialog_utils.dart';
import 'package:adb_tools/utils/update_checker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:toastification/toastification.dart';
import 'package:window_manager/window_manager.dart';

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
              // 左下角退出按钮
              Positioned(
                left: 8,
                bottom: 2,
                child: _ExitButton(),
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

/// 左下角退出按钮，点击弹出确认对话框。
class _ExitButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outline;
    return Tooltip(
      message: '退出',
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () => _confirmExit(context),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(Icons.exit_to_app, size: 18, color: color),
        ),
      ),
    );
  }

  static void _confirmExit(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出 ADB Tools？'),
        content: const Text('确认要退出应用吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              windowManager.close();
            },
            child: const Text('退出'),
          ),
        ],
      ),
    );
  }
}

/// 右下角显示版本号，点击弹出关于对话框 + 发布历史。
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
        final info = snapshot.data;
        final v = info?.version ?? '…';
        final build = info?.buildNumber;
        final label = build != null && build.isNotEmpty && build != '0'
            ? 'v$v ($build)'
            : 'v$v';
        return InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => _showAbout(context, v, build),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: color),
            ),
          ),
        );
      },
    );
  }

  static void _showAbout(
    BuildContext context,
    String currentVersion,
    String? buildNumber,
  ) {
    const repoUrl = 'https://github.com/buyili/adb-tools';
    final appVersion = (buildNumber != null && buildNumber.isNotEmpty && buildNumber != '0')
        ? '$currentVersion ($buildNumber)'
        : currentVersion;
    showDialog(
      context: context,
      builder: (ctx) => AboutDialog(
        applicationName: 'ADB Tools',
        applicationVersion: appVersion,
        applicationLegalese: '© ${DateTime.now().year}',
        children: [
          const SizedBox(height: 8),
          const Divider(),
          const SizedBox(height: 4),
          Text(
            '发布历史',
            style: Theme.of(ctx).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: 420,
            height: 280,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: kReleaseHistory.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) => _ReleaseCard(kReleaseHistory[i]),
            ),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => _openUrl('$repoUrl/releases'),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('在浏览器中查看全部 Releases'),
          ),
          TextButton.icon(
            onPressed: () => _checkUpdate(context, currentVersion, buildNumber),
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('检查更新'),
          ),
        ],
      ),
    );
  }

  static Future<void> _checkUpdate(
    BuildContext context,
    String currentVersion,
    String? buildNumber,
  ) async {
    // 先在按钮上显示 loading，这里简单用 toast + 异步。
    toastification.show(
      context: context,
      title: const Text('正在检查更新…'),
      style: ToastificationStyle.minimal,
      autoCloseDuration: const Duration(seconds: 2),
    );
    try {
      final remote = await UpdateChecker.fetchLatest();
      if (remote == null) {
        if (!context.mounted) return;
        toastification.show(
          context: context,
          title: const Text('无法连接到 GitHub / Gitee'),
          style: ToastificationStyle.minimal,
          type: ToastificationType.warning,
          autoCloseDuration: const Duration(seconds: 3),
        );
        return;
      }
      final cmp = UpdateChecker.compare(currentVersion, remote.tag);
      if (cmp >= 0) {
        if (!context.mounted) return;
        toastification.show(
          context: context,
          title: Text('已是最新版本（v$currentVersion）'),
          style: ToastificationStyle.minimal,
          type: ToastificationType.success,
          autoCloseDuration: const Duration(seconds: 3),
        );
        return;
      }
      // 有更新 → 弹窗。
      if (!context.mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('发现新版本'),
          content: Text(
            '当前 v$currentVersion → 最新 ${remote.tag}\n\n'
            '点击下方按钮在浏览器中下载。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('稍后'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                _openUrl(remote.url);
              },
              child: const Text('去下载'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      toastification.show(
        context: context,
        title: Text('检查失败：$e'),
        style: ToastificationStyle.minimal,
        type: ToastificationType.error,
        autoCloseDuration: const Duration(seconds: 4),
      );
    }
  }

  static Future<void> _openUrl(String url) async {
    // Windows 下用系统默认浏览器打开，零依赖。
    await Process.run('cmd', ['/c', 'start', '', url]);
  }
}

class _ReleaseCard extends StatelessWidget {
  final ReleaseEntry entry;
  const _ReleaseCard(this.entry);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = '${entry.date.year}-${entry.date.month.toString().padLeft(2, '0')}-${entry.date.day.toString().padLeft(2, '0')}';
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('v${entry.version}', style: theme.textTheme.titleSmall),
              const SizedBox(width: 8),
              Text(date, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
            ],
          ),
          const SizedBox(height: 2),
          Text(entry.summary, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          ...entry.changes.map(
            (c) => Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('• ', style: theme.textTheme.bodySmall),
                  Expanded(child: Text(c, style: theme.textTheme.bodySmall)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
