import 'package:adb_tools/components/app_toast.dart';
import 'package:adb_tools/models/adb_env.dart';
import 'package:adb_tools/providers/adb_env_provider.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:adb_tools/utils/adb_env.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 打开「ADB 环境」检测面板。
Future<void> showAdbEnvDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const AdbEnvDialog(),
  );
}

/// ADB 环境面板：看清机器上有哪些 adb、各是什么版本、运行中的 server 是多少版，
/// 并把「执行命令用的 adb」切成其中任意一个。
class AdbEnvDialog extends ConsumerStatefulWidget {
  const AdbEnvDialog({super.key});

  @override
  ConsumerState<AdbEnvDialog> createState() => _AdbEnvDialogState();
}

class _AdbEnvDialogState extends ConsumerState<AdbEnvDialog> {
  @override
  void initState() {
    super.initState();
    // 打开面板才检测：不在启动和 10 秒轮询里起额外进程
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(adbEnvProvider.notifier).scan();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(adbEnvProvider);
    final report = state.report;

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            Icons.developer_board,
            size: 20,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 8),
          const Text('ADB 环境'),
          const Spacer(),
          IconButton(
            tooltip: '重新检测',
            onPressed: state.scanning
                ? null
                : () => ref.read(adbEnvProvider.notifier).scan(),
            icon: state.scanning
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 18),
          ),
        ],
      ),
      content: SizedBox(
        width: 620,
        height: 520,
        child: report == null
            ? _buildLoading()
            : _buildContent(report, state),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  Widget _buildLoading() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(height: 12),
          Text('正在检测 adb 环境…', style: TextStyle(fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildContent(AdbEnvReport report, AdbEnvState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ..._buildBanners(report, state),
        _sectionLabel('当前使用'),
        const SizedBox(height: 4),
        _currentCard(report, state),
        const SizedBox(height: 12),
        _sectionLabel('检测到的 adb', trailing: '${report.candidates.length} 个'),
        const SizedBox(height: 4),
        Expanded(child: _candidateList(report, state)),
        const SizedBox(height: 12),
        _sectionLabel('运行中的 adb server'),
        const SizedBox(height: 4),
        _serverCard(report),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 顶部提示
  // ---------------------------------------------------------------------------

  List<Widget> _buildBanners(AdbEnvReport report, AdbEnvState state) {
    final banners = <Widget>[];
    final theme = Theme.of(context);

    if (report.pathCount == 0) {
      banners.add(_Banner(
        icon: Icons.error_outline,
        color: theme.colorScheme.error,
        message: '未在 PATH 中找到 adb',
        detail: '可在下面选应用内置的 adb 直接用，不必再配环境变量。',
      ));
    } else if (report.pathCount > 1) {
      banners.add(_Banner(
        icon: Icons.info_outline,
        color: theme.colorScheme.primary,
        message: '检测到 ${report.pathCount} 个 adb',
        detail: 'PATH 顺序决定默认用哪一个（PATH #1 最优先），可在下面直接指定。',
      ));
    }

    if (report.serverVersionMismatchFor(state.pinnedPath)) {
      final serverCode = report.server.versionCode;
      final clientCode = report.clientFor(state.pinnedPath)?.versionCode;
      banners.add(_Banner(
        icon: Icons.warning_amber_rounded,
        color: theme.brightness == Brightness.dark
            ? const Color(0xFFFFB74D)
            : const Color(0xFFEF8B00),
        message: 'adb server 版本（$serverCode）与当前 client（$clientCode）不一致',
        detail: '下一条 adb 命令会自动重启 server，连接会短暂中断。',
      ));
    }

    if (banners.isEmpty) return const [];
    return [
      ...banners,
      const SizedBox(height: 10),
    ];
  }

  // ---------------------------------------------------------------------------
  // 当前使用
  // ---------------------------------------------------------------------------

  Widget _currentCard(AdbEnvReport report, AdbEnvState state) {
    final theme = Theme.of(context);
    // 自动模式下应用真正执行的是解析出来的那条，和 PATH #1 通常一致但不必定，
    // 直接把它列出来，用户能自己核对「投屏用的是不是这一个」
    final resolved = state.isPinned ? null : AdbEnv.resolvedPath;
    // PATH 里没有 adb 但解析到了随包内置的那个时，clientFor 会给 null；
    // 这时按解析到的路径回查候选，版本才不会显示成「未检测到」
    final client = report.clientFor(state.pinnedPath) ??
        (resolved == null ? null : _candidateAt(report, resolved));

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.play_circle_outline,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                // 路径完整显示，宽度不够就折行，不省略
                child: Text(
                  state.label,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                  ),
                ),
              ),
              if (state.isPinned)
                TextButton(
                  onPressed: () => _useAuto(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 28),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 12),
                  ),
                  child: const Text('回到自动'),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            client == null
                ? '未检测到可用的 adb'
                : '版本 ${client.versionText}'
                    '${client.buildText.isEmpty ? '' : '  ·  ${client.buildText}'}',
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (!state.isPinned) ...[
            const SizedBox(height: 2),
            Text(
              // 长路径完整折行，不省略
              '实际使用：${resolved ?? '未找到 adb'}',
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11,
                color: resolved == null
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _pickAdbFile,
                icon: const Icon(Icons.folder_open, size: 16),
                label: const Text('选择文件…'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: _restartServer,
                icon: const Icon(Icons.restart_alt, size: 16),
                label: const Text('重启 server'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  textStyle: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 在候选列表里按路径找一条（Windows 上路径不区分大小写）
  AdbCandidate? _candidateAt(AdbEnvReport report, String path) {
    final target = path.toLowerCase();
    for (final candidate in report.candidates) {
      if (candidate.path.toLowerCase() == target) return candidate;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 候选列表
  // ---------------------------------------------------------------------------

  Widget _candidateList(AdbEnvReport report, AdbEnvState state) {
    final effective = report.clientFor(state.pinnedPath);

    if (report.candidates.isEmpty) {
      return const Center(
        child: Text('没有找到任何 adb', style: TextStyle(fontSize: 12)),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: report.candidates.length,
        separatorBuilder: (_, __) => Divider(
          height: 1,
          indent: 12,
          endIndent: 12,
          color: Theme.of(context).colorScheme.outlineVariant.withValues(
                alpha: 0.5,
              ),
        ),
        itemBuilder: (context, index) {
          final candidate = report.candidates[index];
          return _CandidateTile(
            candidate: candidate,
            selected: effective != null && effective.path == candidate.path,
            onSelect: () => _pin(candidate),
            onCopy: () => _copyPath(candidate.path),
            onRemove: candidate.source == AdbSource.manual
                ? () => _removeManual(candidate)
                : null,
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // server 状态
  // ---------------------------------------------------------------------------

  Widget _serverCard(AdbEnvReport report) {
    final theme = Theme.of(context);
    final server = report.server;
    final running = server.running;
    final color = running
        ? (theme.brightness == Brightness.dark
            ? const Color(0xFF66BB6A)
            : const Color(0xFF2E7D32))
        : theme.colorScheme.outline;

    final source = server.exePath;
    final pid = server.pid;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(
                server.stateText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '端口 ${AdbEnv.adbServerPort}',
                style: TextStyle(
                  fontSize: 11,
                  color: theme.colorScheme.outline,
                ),
              ),
              if (!running) ...[
                const SizedBox(width: 10),
                Text(
                  '下一条 adb 命令会自动启动',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ],
          ),
          if (running) ...[
            const SizedBox(height: 4),
            // host:version 只回协议码 1.0.41，platform-tools 版本得另外问
            Row(
              children: [
                Text(
                  '版本 ${server.versionText}',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Tooltip(
                    message: _platformToolsTooltip(server),
                    child: Text(
                      'Platform-Tools ${server.platformToolsText}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: server.platformToolsKnown
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.outline,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '来源 ',
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.outline,
                  ),
                ),
                Expanded(
                  // 完整路径，超宽折行
                  child: Text(
                    source == null
                        ? '未知${pid == null ? '' : '（PID $pid）'}'
                        : '$source${pid == null ? '' : '（PID $pid）'}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
            if (server.error != null) ...[
              const SizedBox(height: 2),
              Text(
                '版本查询失败：${server.error}',
                style: TextStyle(fontSize: 11, color: theme.colorScheme.error),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// 「Platform-Tools 36.0.2-…」这段的 tooltip：说清版本号是问来的还是推测的
  String _platformToolsTooltip(AdbServerStatus server) {
    if (!server.platformToolsKnown) {
      return '未探到持有 ${AdbEnv.adbServerPort} 的进程或版本查询失败，可点右上角重新检测';
    }
    final from = server.platformToolsSource ?? server.exePath ?? '未知路径';
    if (server.platformToolsInferred) {
      return '未探到持有 ${AdbEnv.adbServerPort} 的进程，按协议码相同的 adb 推测：$from';
    }
    return '来自 server 进程：$from';
  }

  // ---------------------------------------------------------------------------
  // 操作
  // ---------------------------------------------------------------------------

  Future<void> _pin(AdbCandidate candidate) async {
    final notifier = ref.read(adbEnvProvider.notifier);
    final ok = await notifier.pin(candidate.path);
    if (!mounted) return;

    if (!ok) {
      AppToast.error('这个 adb 用不了', description: candidate.path);
      return;
    }

    AppToast.success(
      '已切换 adb',
      description: '${candidate.versionText}  ·  ${candidate.path}',
    );
    // 不用重新扫描：候选列表和版本号都没变，只是「用哪一条」变了，
    // 面板里的当前使用/使用中标记直接按 state.pinnedPath 重算即可。
    refreshDeviceList(ref);
  }

  Future<void> _useAuto() async {
    final notifier = ref.read(adbEnvProvider.notifier);
    await notifier.pin(null);
    if (!mounted) return;
    AppToast.info('已改为自动', description: '按系统 PATH 使用 adb');
    refreshDeviceList(ref);
  }

  Future<void> _pickAdbFile() async {
    String? path;
    try {
      final result = await FilePicker.pickFiles(
        dialogTitle: '选择 adb 可执行文件',
        type: FileType.any,
        lockParentWindow: true,
      );
      path = result?.files.single.path;
    } catch (e) {
      AppToast.error('选择文件失败', description: '$e');
      return;
    }
    if (path == null || path.isEmpty || !mounted) return;

    final notifier = ref.read(adbEnvProvider.notifier);
    await notifier.addManualPath(path);
    if (!mounted) return;

    final ok = await notifier.pin(path);
    if (!mounted) return;
    if (!ok) {
      AppToast.error('这个文件不可用', description: path);
      return;
    }
    AppToast.success('已切换 adb', description: path);
    refreshDeviceList(ref);
  }

  Future<void> _removeManual(AdbCandidate candidate) async {
    final notifier = ref.read(adbEnvProvider.notifier);
    await notifier.removeManualPath(candidate.path);
    if (!mounted) return;
    AppToast.info('已移除', description: candidate.path);
  }

  Future<void> _restartServer() async {
    AppToast.info('正在重启 adb server…');
    final ok = await ref.read(adbEnvProvider.notifier).restartServer();
    if (!mounted) return;

    AppToast.dismissAll();
    if (ok) {
      AppToast.success('adb server 已重启');
      refreshDeviceList(ref);
    } else {
      AppToast.error('重启 adb server 失败', description: '详见右侧 Output 面板');
    }
  }

  Future<void> _copyPath(String path) async {
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) return;
    AppToast.success('已复制路径', description: path);
  }

  Widget _sectionLabel(String title, {String? trailing}) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.primary,
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 6),
          Text(
            trailing,
            style: TextStyle(fontSize: 11, color: theme.colorScheme.outline),
          ),
        ],
      ],
    );
  }
}

/// 一条候选 adb 的行。
///
/// 点整行就是「用这个」；右侧 hover 出「复制路径」「移除」（仅手动添加的）。
class _CandidateTile extends StatefulWidget {
  const _CandidateTile({
    required this.candidate,
    required this.selected,
    required this.onSelect,
    required this.onCopy,
    this.onRemove,
  });

  final AdbCandidate candidate;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onCopy;
  final VoidCallback? onRemove;

  @override
  State<_CandidateTile> createState() => _CandidateTileState();
}

class _CandidateTileState extends State<_CandidateTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final candidate = widget.candidate;
    final enabled = candidate.exists;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? widget.onSelect : null,
        child: Container(
          color: widget.selected
              ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
              : Colors.transparent,
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  widget.selected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  size: 16,
                  color: widget.selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outlineVariant,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          // 不截断：长路径折行，行高跟着变
                          child: Text(
                            candidate.path,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              color: enabled
                                  ? theme.colorScheme.onSurface
                                  : theme.colorScheme.outline,
                              decoration: enabled
                                  ? null
                                  : TextDecoration.lineThrough,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _Chip(text: candidate.sourceLabel),
                        if (widget.selected) ...[
                          const SizedBox(width: 4),
                          _Chip(
                            text: '使用中',
                            color: theme.colorScheme.primary,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _detailText(candidate),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: candidate.error != null
                            ? theme.colorScheme.error
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              // hover 才浮出操作，平时不抢视线
              Opacity(
                opacity: _hover ? 1 : 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '复制路径',
                      onPressed: _hover ? widget.onCopy : null,
                      icon: const Icon(Icons.copy_all_outlined, size: 15),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                    ),
                    if (widget.onRemove != null)
                      IconButton(
                        tooltip: '移除（不影响文件本身）',
                        onPressed: _hover ? widget.onRemove : null,
                        icon: const Icon(Icons.remove_circle_outline, size: 15),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _detailText(AdbCandidate candidate) {
    if (!candidate.exists) return candidate.error ?? '文件不存在';

    final parts = <String>['版本 ${candidate.versionText}'];
    if (candidate.buildText.isNotEmpty) parts.add(candidate.buildText);
    if (candidate.tooOld) parts.add('版本过旧，建议 1.0.41+');
    if (candidate.error != null) parts.add(candidate.error!);
    return parts.join('  ·  ');
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = color ?? theme.colorScheme.outline;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: accent.withValues(alpha: 0.5)),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10, height: 1.3, color: accent),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.color,
    required this.message,
    this.detail,
  });

  final IconData icon;
  final Color color;
  final String message;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail!,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
