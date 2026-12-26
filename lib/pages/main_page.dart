import 'dart:async';
import 'dart:io';

import 'package:adb_tools/components/app_toast.dart';
import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/pages/adb_env_dialog.dart';
import 'package:adb_tools/pages/man_page/left_side.dart';
import 'package:adb_tools/pages/man_page/right_side.dart';
import 'package:adb_tools/providers/adb_env_provider.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:adb_tools/utils/dialog_utils.dart';
import 'package:adb_tools/utils/shell_menu_utils.dart';
import 'package:adb_tools/utils/update_checker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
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
    var notifier = ref.read(deviceListNotifierProvider);
    notifier.setHistoryDevices(dbDevices);
    // 历史设备在离线状态下也要显示自定义名称
    notifier.applyAliases(await Db.getDeviceAliases());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
            // 左下角：右键菜单 + ADB 环境 + 退出
            Positioned(
              left: 8,
              bottom: 2,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _ShellMenuButton(),
                  const SizedBox(width: 6),
                  const _ToolbarDivider(),
                  const SizedBox(width: 6),
                  const _AdbEnvButton(),
                  const SizedBox(width: 4),
                  _ExitButton(),
                ],
              ),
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

/// 右下角显示版本号，点击弹出关于对话框（版本信息 + 检查更新入口）。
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
      builder: (_) => AboutDialog(
        applicationName: 'ADB Tools',
        applicationVersion: appVersion,
        applicationLegalese: '© ${DateTime.now().year}',
        children: [
          const SizedBox(height: 8),
          const Divider(),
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
    // 先在按钮上显示 loading，这里简单用提示 + 异步。
    AppToast.info('正在检查更新…');
    try {
      final result = await UpdateChecker.fetchLatest();
      if (!result.isSuccess) {
        if (!context.mounted) return;
        AppToast.dismissAll();
        AppToast.warning(
          '检查更新失败',
          description: result.error,
          actionLabel: '打开 Releases 页',
          onAction: () => _openUrl('https://github.com/buyili/adb-tools/releases'),
        );
        return;
      }
      final remote = result.release!;
      final cmp = UpdateChecker.compare(currentVersion, remote.tag);
      if (cmp >= 0) {
        if (!context.mounted) return;
        AppToast.dismissAll();
        AppToast.success('已是最新版本（v$currentVersion）');
        return;
      }
      // 有更新 → 弹窗。
      if (!context.mounted) return;
      AppToast.dismissAll();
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
      AppToast.dismissAll();
      AppToast.error('检查更新失败', description: '$e');
    }
  }

  static Future<void> _openUrl(String url) async {
    // Windows 下用系统默认浏览器打开，零依赖。
    await Process.run('cmd', ['/c', 'start', '', url]);
  }
}

/// 左下角右键菜单管理按钮。
///
/// 点击后弹出对话框，展示当前状态并允许安装 / 更新 / 卸载
/// Windows Shell 右键菜单项"使用 ADBTools 打开"。
class _ShellMenuButton extends StatefulWidget {
  const _ShellMenuButton();

  @override
  State<_ShellMenuButton> createState() => _ShellMenuButtonState();
}

class _ShellMenuButtonState extends State<_ShellMenuButton> {
  bool _installed = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final installed = await ShellMenuUtils.isInstalled();
    if (!mounted) return;
    setState(() {
      _installed = installed;
      _loading = false;
    });
  }

  Future<void> _install() async {
    setState(() => _loading = true);
    final ok = await ShellMenuUtils.install();
    if (!mounted) return;
    setState(() => _loading = false);
    if (ok) {
      AppToast.success('右键菜单已安装');
      await _refreshStatus();
    } else {
      AppToast.error('安装失败', description: '无法写入注册表');
    }
  }

  Future<void> _uninstall() async {
    setState(() => _loading = true);
    final ok = await ShellMenuUtils.uninstall();
    if (!mounted) return;
    setState(() => _loading = false);
    if (ok) {
      AppToast.success('右键菜单已移除');
      await _refreshStatus();
    } else {
      AppToast.error('移除失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _installed
        ? Colors.green
        : Theme.of(context).colorScheme.outline;
    final icon = _loading
        ? Icons.hourglass_empty
        : (_installed ? Icons.check_circle : Icons.add_circle_outline);

    return Tooltip(
      message: _installed ? '右键菜单已安装，点击管理' : '安装右键菜单',
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: _loading ? null : () => _showDialog(context),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }

  Future<void> _showDialog(BuildContext context) async {
    final exePath = Platform.resolvedExecutable;
    final registeredPath = await ShellMenuUtils.getInstalledPath();
    final needsUpdate = registeredPath != null && registeredPath != exePath;
    final buildMode = ShellMenuUtils.buildModeLabel;

    if (!context.mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('右键菜单管理'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _InfoRow('当前构建', buildMode, highlight: true),
            const SizedBox(height: 6),
            _InfoRow('菜单名称', ShellMenuUtils.menuLabel),
            const SizedBox(height: 6),
            _InfoRow('作用范围', '所有文件 (*)'),
            const SizedBox(height: 6),
            _InfoRow('EXE 路径', exePath),
            const SizedBox(height: 6),
            _InfoRow('注册表', ShellMenuUtils.regBase),
            const SizedBox(height: 12),
            if (_installed && registeredPath != null) ...[
              Text(
                needsUpdate
                    ? '⚠ 已注册路径与当前 EXE 不一致，建议更新。'
                    : '✓ 右键菜单已正确注册。',
                style: TextStyle(
                  fontSize: 13,
                  color: needsUpdate
                      ? Colors.orange
                      : Colors.green,
                ),
              ),
              if (needsUpdate) ...[
                const SizedBox(height: 4),
                Text(
                  '已注册: $registeredPath',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(ctx).colorScheme.outline,
                  ),
                ),
              ],
            ] else if (_installed) ...[
              const Text(
                '✓ 右键菜单已注册。',
                style: TextStyle(fontSize: 13, color: Colors.green),
              ),
            ] else ...[
              const Text(
                '右键菜单未注册，点击下方"安装"按钮添加。',
                style: TextStyle(fontSize: 13),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
          if (_installed) ...[
            FilledButton.tonal(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _install();
              },
              child: Text(needsUpdate ? '更新' : '重新注册'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _uninstall();
              },
              child: const Text('移除'),
            ),
          ] else ...[
            FilledButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _install();
              },
              child: const Text('安装'),
            ),
          ],
        ],
      ),
    );
  }
}

/// 左下角工具行的分组竖线：把「文件 / 菜单类」与「环境类」入口分开
class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 14,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}

/// 左下角「ADB 环境」入口。
///
/// 图标颜色反映当前状态：手动指定过 adb 用 primary，自动（PATH）用 outline。
/// 具体用的哪个 adb 放在 tooltip 里，点开是检测面板。
class _AdbEnvButton extends ConsumerWidget {
  const _AdbEnvButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(adbEnvProvider);
    final scheme = Theme.of(context).colorScheme;
    final color = state.isPinned ? scheme.primary : scheme.outline;

    return Tooltip(
      message: 'ADB 环境 · ${state.label}',
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () => showAdbEnvDialog(context),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(Icons.developer_board, size: 18, color: color),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;
  const _InfoRow(this.label, this.value, {this.highlight = false});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 70,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: highlight ? FontWeight.bold : null,
              color: highlight
                  ? (value == 'Debug' ? Colors.orange : Colors.green)
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}
