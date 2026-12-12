import 'package:adb_tools/models/cmd_task.dart';
import 'package:adb_tools/providers/output_text_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:toastification/toastification.dart';

TextStyle _textStyle = const TextStyle(fontSize: 12.0);

/// 高危命令关键字：命中后重跑前需要弹确认框
/// 注意 `rm` 必须按参数边界匹配，避免把普通词（如含 rm 的路径）误判
const List<String> _dangerousKeywords = ['install', 'push', 'uninstall', 'pm clear'];
final RegExp _rmArgPattern = RegExp(r'(^|\s)rm(\s|$)');

// log output view
class OutputView extends ConsumerStatefulWidget {
  const OutputView({
    super.key,
    this.onRerun,
    this.onFill,
  });

  /// 点击「重跑」按钮：立即重新执行该条命令（高危命令先弹确认）
  final void Function(String cmd)? onRerun;

  /// 点击「回填」按钮：把命令填回输入框，待用户确认后再执行
  final void Function(String cmd)? onFill;

  @override
  ConsumerState<OutputView> createState() => _OutputViewState();
}

class _OutputViewState extends ConsumerState<OutputView> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    ref.read(outputTextProvider).addListener(() {
      // scroll to top when offset is not 0
      if (_scrollController.offset != 0) {
        _scrollController.jumpTo(_scrollController.position.minScrollExtent);
      }
    });
  }

  /// 判断是否为高危命令
  bool _isDangerous(String cmd) {
    final lower = cmd.toLowerCase();
    return _dangerousKeywords.any((kw) => lower.contains(kw)) ||
        _rmArgPattern.hasMatch(lower);
  }

  /// 复制命令到剪贴板
  void _copyCommand(String cmd) {
    Clipboard.setData(ClipboardData(text: cmd));
    toastification.show(
      style: ToastificationStyle.simple,
      title: const Text('复制成功'),
      alignment: Alignment.topCenter,
      autoCloseDuration: const Duration(seconds: 1),
      backgroundColor: Theme.of(context).colorScheme.surface,
      foregroundColor: Theme.of(context).colorScheme.primary,
    );
  }

  /// 弹窗查看完整输出
  void _showFullOutput(CmdTask task) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: SelectableText(
            task.cmd,
            style: const TextStyle(fontSize: 14.0, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: SelectableText(
                task.output.isEmpty ? '(no output)' : task.output,
                style: _textStyle,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  /// 重跑入口：高危命令先弹确认框，确认后再执行
  void _handleRerun(CmdTask task) {
    final cmd = task.cmd;
    if (!_isDangerous(cmd)) {
      widget.onRerun?.call(cmd);
      return;
    }

    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Re-run command?'),
          content: SelectableText(
            cmd,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13.0),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                widget.onRerun?.call(cmd);
              },
              child: const Text('Run'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey, width: 1.0),
        borderRadius: const BorderRadius.all(Radius.circular(10.0)),
      ),
      child: Consumer(
        builder: (context, ref, child) {
          OutputTextNotifier outputTextNotifier = ref.watch(outputTextProvider);
          return ListView.builder(
            itemCount: outputTextNotifier.tasks.length,
            padding: const EdgeInsets.symmetric(horizontal: 12.0),
            reverse: true,
            controller: _scrollController,
            itemBuilder: (context, index) {
              CmdTask task = outputTextNotifier.tasks[outputTextNotifier.tasks.length - 1 - index];
              // running 中的条目不允许重跑/回填；脱敏命令（pair 用 ****** 占位）重跑无意义
              final bool locked = task.status == CmdTaskStatus.running ||
                  task.cmd.contains('******');
              final bool canRerun = !locked && widget.onRerun != null;
              final bool canFill = !locked && widget.onFill != null;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          task.cmd,
                          style: const TextStyle(
                            fontSize: 14.0,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      // 复制命令
                      IconButton(
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        tooltip: 'Copy command',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () => _copyCommand(task.cmd),
                      ),
                      const SizedBox(width: 4.0),
                      // 查看完整输出
                      IconButton(
                        icon: const Icon(Icons.description_rounded, size: 16),
                        tooltip: 'View full output',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: () => _showFullOutput(task),
                      ),
                      const SizedBox(width: 4.0),
                      // 回填：把命令填回输入框，可修改后再执行
                      IconButton(
                        icon: const Icon(Icons.upload_rounded, size: 16),
                        tooltip: 'Fill command into input box',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: canFill ? () => widget.onFill!(task.cmd) : null,
                      ),
                      const SizedBox(width: 4.0),
                      // 重跑：立即重新执行该条命令
                      IconButton(
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        tooltip: 'Re-run command',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        onPressed: canRerun ? () => _handleRerun(task) : null,
                      ),
                      const SizedBox(width: 4.0),
                      Text(
                        task.status,
                        style: TextStyle(
                          fontSize: 14.0,
                          color: CmdTaskStatus.getColor(task.status),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 1.0),
                  SelectableText(task.output, style: _textStyle),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
