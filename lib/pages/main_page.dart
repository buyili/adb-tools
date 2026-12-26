import 'dart:async';
import 'dart:io';

import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/pages/man_page/left_side.dart';
import 'package:adb_tools/pages/man_page/right_side.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:adb_tools/utils/changelog.dart';
import 'package:adb_tools/utils/dialog_utils.dart';
import 'package:adb_tools/utils/shell_menu_utils.dart';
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
    var notifier = ref.read(deviceListNotifierProvider);
    notifier.setHistoryDevices(dbDevices);
    // 历史设备在离线状态下也要显示自定义名称
    notifier.applyAliases(await Db.getDeviceAliases());
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      key: appScaffoldMessengerKey,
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
              // 左下角：右键菜单 + 退出
              Positioned(
                left: 8,
                bottom: 2,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ShellMenuButton(),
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
      ),
    );
  }
}

/// 带动效的发布历史列表。
///
/// - 加载中：shimmer 骨架屏
/// - 数据到达：卡片逐张淡入 + 上滑（staggered 入场）
/// - 每张卡片 hover：微缩放 + shadow 加深
class _AnimatedReleaseList extends StatefulWidget {
  final Future<List<ReleaseEntry>?> future;
  final List<ReleaseEntry> fallback;
  const _AnimatedReleaseList({required this.future, required this.fallback});

  @override
  State<_AnimatedReleaseList> createState() => _AnimatedReleaseListState();
}

class _AnimatedReleaseListState extends State<_AnimatedReleaseList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerCtrl;
  final _listKey = GlobalKey<AnimatedListState>();
  final List<ReleaseEntry> _items = [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
    widget.future.then((data) {
      if (!mounted) return;
      final entries = data ?? widget.fallback;
      setState(() => _loaded = true);
      // 逐张插入 AnimatedList，触发入场动画
      for (var i = 0; i < entries.length; i++) {
        Future.delayed(Duration(milliseconds: 70 * i), () {
          if (!mounted) return;
          _items.add(entries[i]);
          final state = _listKey.currentState;
          if (state != null) {
            state.insertItem(_items.length - 1, duration: const Duration(milliseconds: 400));
          } else {
            setState(() {});
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _shimmerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return _ShimmerSkeleton(controller: _shimmerCtrl);
    }
    return AnimatedList(
      key: _listKey,
      initialItemCount: _items.length,
      itemBuilder: (context, index, animation) {
        return _FadeSlideTransition(
          animation: animation,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _ReleaseCard(_items[index]),
          ),
        );
      },
    );
  }
}

/// 入场动画：淡入 + 轻微上滑。
class _FadeSlideTransition extends StatelessWidget {
  final Animation<double> animation;
  final Widget child;
  const _FadeSlideTransition({required this.animation, required this.child});

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.2),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// Shimmer 骨架屏（加载态）。
class _ShimmerSkeleton extends StatelessWidget {
  final AnimationController controller;
  const _ShimmerSkeleton({required this.controller});

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainerHighest;
    final highlight = Theme.of(context).colorScheme.surface;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        final t = controller.value;
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            return LinearGradient(
              colors: [base, highlight, base],
              stops: const [0.0, 0.5, 1.0],
              begin: Alignment(-1.0 + 2.0 * t, 0),
              end: Alignment(-0.6 + 2.0 * t, 0),
            ).createShader(bounds);
          },
          child: child!,
        );
      },
      child: Column(
        children: List.generate(
          4,
          (_) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Container(
              height: 62,
              decoration: BoxDecoration(
                color: base,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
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
            child: _AnimatedReleaseList(
              future: ChangelogFetcher.fetchAll(),
              fallback: kFallbackReleaseHistory,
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

class _ReleaseCard extends StatefulWidget {
  final ReleaseEntry entry;
  const _ReleaseCard(this.entry);

  @override
  State<_ReleaseCard> createState() => _ReleaseCardState();
}

class _ReleaseCardState extends State<_ReleaseCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = '${widget.entry.date.year}-${widget.entry.date.month.toString().padLeft(2, '0')}-${widget.entry.date.day.toString().padLeft(2, '0')}';
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _VersionChipState._openUrl(widget.entry.url),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          transform: Matrix4.identity()..scale(_hover ? 1.02 : 1.0),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: theme.colorScheme.shadow.withValues(alpha: _hover ? 0.12 : 0.04),
                blurRadius: _hover ? 10 : 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('v${widget.entry.version}', style: theme.textTheme.titleSmall),
                  const SizedBox(width: 8),
                  Text(date, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline)),
                  const Spacer(),
                  Icon(Icons.open_in_new, size: 14, color: theme.colorScheme.outline),
                ],
              ),
              if (widget.entry.body != null && widget.entry.body!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  widget.entry.body!.length > 180 ? '${widget.entry.body!.substring(0, 180)}…' : widget.entry.body!,
                  style: theme.textTheme.bodySmall,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );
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
      toastification.show(
        context: context,
        title: const Text('右键菜单已安装'),
        style: ToastificationStyle.minimal,
        type: ToastificationType.success,
        autoCloseDuration: const Duration(seconds: 2),
      );
      await _refreshStatus();
    } else {
      toastification.show(
        context: context,
        title: const Text('安装失败'),
        description: const Text('无法写入注册表'),
        style: ToastificationStyle.minimal,
        type: ToastificationType.error,
        autoCloseDuration: const Duration(seconds: 3),
      );
    }
  }

  Future<void> _uninstall() async {
    setState(() => _loading = true);
    final ok = await ShellMenuUtils.uninstall();
    if (!mounted) return;
    setState(() => _loading = false);
    if (ok) {
      toastification.show(
        context: context,
        title: const Text('右键菜单已移除'),
        style: ToastificationStyle.minimal,
        type: ToastificationType.success,
        autoCloseDuration: const Duration(seconds: 2),
      );
      await _refreshStatus();
    } else {
      toastification.show(
        context: context,
        title: const Text('移除失败'),
        style: ToastificationStyle.minimal,
        type: ToastificationType.error,
        autoCloseDuration: const Duration(seconds: 3),
      );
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
