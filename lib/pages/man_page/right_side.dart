import 'dart:async';
import 'dart:convert';

import 'package:adb_tools/ashell_autocomplete.dart';
import 'package:adb_tools/pages/man_page/right_side/clickable_text.dart';
import 'package:adb_tools/pages/man_page/right_side/output_view.dart';
import 'package:adb_tools/pages/man_page/right_side/remaining_commands_tooltip.dart';
import 'package:adb_tools/pages/man_page/right_side/scrcpy_option_form.dart';
import 'package:adb_tools/providers/config_provider.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:adb_tools/providers/output_text_model.dart';
import 'package:adb_tools/models/command_example.dart';
import 'package:adb_tools/models/device.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../db/db.dart';
import '../../utils/adb_utils.dart';

/// right side widget
class RightSideWidget extends ConsumerStatefulWidget {
  const RightSideWidget({
    super.key,
  });

  @override
  ConsumerState<RightSideWidget> createState() => _RightSideWidgetState();
}

class _RightSideWidgetState extends ConsumerState<RightSideWidget> {
  final _textController = TextEditingController();
  final _commandFocusNode = FocusNode();
  final _previewLayerLink = LayerLink();
  final _previewKey = GlobalKey();
  final _suggestionScrollController = ScrollController();

  bool turnScreenOff = false;
  List<CommandExample> commandExamples = [];

  // --- 输入补全相关状态 ---
  ShellAutocompleteData? _autocompleteData;
  List<ShellSuggestion> _suggestions = const <ShellSuggestion>[];
  int _highlightIndex = -1;
  Timer? _debounce;
  OverlayEntry? _suggestionOverlay;
  bool _suppressSuggestionRefresh = false;

  // 已安装包名缓存（按设备序列号）
  List<String> _installedPackages = const <String>[];
  String? _packagesDeviceSerial;
  bool _packagesLoaded = false;
  bool _packagesLoading = false;

  @override
  void initState() {
    super.initState();
    _textController.addListener(_onCommandChanged);
    _commandFocusNode.addListener(_onFocusChange);
    _loadPrefs();
    _loadCommandExamples();
    _loadAutocompleteData();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _suggestionOverlay?.remove();
    _suggestionOverlay = null;
    _textController.removeListener(_onCommandChanged);
    _commandFocusNode.removeListener(_onFocusChange);
    _textController.dispose();
    _commandFocusNode.dispose();
    _suggestionScrollController.dispose();
    super.dispose();
  }

  void _onCommandChanged() {
    // preview 需要立即跟随输入刷新
    setState(() {});
    // 点击补全项后禁止自动弹出新补全提示，直到用户继续输入
    if (_suppressSuggestionRefresh) return;
    // 补全候选做防抖，避免每次按键都全量过滤
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), _refreshSuggestions);
  }

  void _onFocusChange() {
    if (!_commandFocusNode.hasFocus) {
      // 延迟隐藏，避免点击候选项时因失焦导致点击失效
      Future.delayed(const Duration(milliseconds: 150), () {
        if (mounted && !_commandFocusNode.hasFocus) {
          _hideSuggestions();
        }
      });
    }
  }

  Future<void> _loadAutocompleteData() async {
    try {
      final data = await ShellAutocompleteData.load();
      if (!mounted) return;
      setState(() {
        _autocompleteData = data;
      });
      _refreshSuggestions();
    } catch (_) {
      // 资源加载失败时静默降级，不影响其它功能
    }
  }

  /// 构建命令预览字符串，与 _toggleExecute 执行逻辑一致
  String _buildPreviewCommand(DeviceInfo? selectedDevice) {
    final text = _textController.text.trim();
    // if (text.isEmpty) return '';

    var command = text.replaceAll(RegExp('^adb'), '').replaceAll('\n', '');
    var args = command.split(' ').where((arg) => arg.isNotEmpty).toList();

    var previewArgs = <String>[];
    if (selectedDevice != null) {
      previewArgs.addAll(['-s', selectedDevice.serialNumber]);
    }
    previewArgs.addAll(args);

    return 'adb ${previewArgs.join(' ')}';
  }

  // ---------------------------------------------------------------------------
  // 输入补全
  // ---------------------------------------------------------------------------

  void _refreshSuggestions() {
    final data = _autocompleteData;
    final text = _textController.text;
    if (data == null || text.trim().isEmpty) {
      setState(() {
        _suggestions = const <ShellSuggestion>[];
        _highlightIndex = -1;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _hideSuggestions();
      });
      return;
    }

    final ctx = detectSuggestionContext(text);
    // 包名补全依赖设备已安装包列表，按需拉取并缓存
    if (ctx.type == ShellSuggestionType.package) {
      _ensurePackages();
    }

    final suggestions = data.suggest(ctx, packages: _installedPackages);
    setState(() {
      _suggestions = suggestions;
      _highlightIndex = -1;
    });

    // 等 preview 完成布局后再显示/刷新浮层，确保 LayerLink 锚点可用
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (suggestions.isEmpty) {
        _hideSuggestions();
      } else {
        _showSuggestions();
      }
    });
  }

  Future<void> _ensurePackages() async {
    final device = ref.read(selectedDeviceProvider);
    if (device == null) return;
    if (_packagesDeviceSerial == device.serialNumber && _packagesLoaded) return;
    if (_packagesLoading) return;
    _packagesLoading = true;
    try {
      final pkgs = await ADBUtils.getInstalledPackages(device.serialNumber);
      if (!mounted) return;
      setState(() {
        _installedPackages = pkgs;
        _packagesDeviceSerial = device.serialNumber;
        _packagesLoaded = true;
      });
      // 包名就绪后重新计算一次候选
      _refreshSuggestions();
    } catch (_) {
      // 拉取失败时静默降级，包名候选为空即可
    } finally {
      _packagesLoading = false;
    }
  }

  void _showSuggestions() {
    if (_suggestionOverlay != null) {
      _suggestionOverlay!.markNeedsBuild();
      return;
    }
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    _suggestionOverlay = OverlayEntry(
      builder: (_) => _buildSuggestionOverlay(),
    );
    overlay.insert(_suggestionOverlay!);
  }

  void _hideSuggestions() {
    _suggestionOverlay?.remove();
    _suggestionOverlay = null;
  }

  double _previewWidth() {
    final ctx = _previewKey.currentContext;
    if (ctx != null) {
      final box = ctx.findRenderObject();
      if (box is RenderBox && box.hasSize) {
        return box.size.width;
      }
    }
    return 320;
  }

  String? _descriptionFor(ShellSuggestion s) {
    if (s.type != ShellSuggestionType.command) return null;
    for (final c
        in _autocompleteData?.commands ?? const <ShellCommandExample>[]) {
      if (c.command == s.text) return c.description;
    }
    return null;
  }

  Widget _buildSuggestionOverlay() {
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: _previewWidth(),
      child: CompositedTransformFollower(
        link: _previewLayerLink,
        targetAnchor: Alignment.bottomLeft,
        followerAnchor: Alignment.topLeft,
        offset: const Offset(0, 2),
        child: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          color: colorScheme.surface,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: ListView.builder(
              controller: _suggestionScrollController,
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _suggestions.length,
              itemBuilder: (context, index) {
                final s = _suggestions[index];
                return _SuggestionTile(
                  suggestion: s,
                  highlighted: index == _highlightIndex,
                  description: _descriptionFor(s),
                  onTap: () => _applySuggestion(s),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  void _moveHighlight(int delta) {
    if (_suggestions.isEmpty) return;
    setState(() {
      if (_highlightIndex < 0) {
        _highlightIndex = delta > 0 ? 0 : _suggestions.length - 1;
      } else {
        _highlightIndex = (_highlightIndex + delta) % _suggestions.length;
        if (_highlightIndex < 0) {
          _highlightIndex += _suggestions.length;
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _suggestionOverlay?.markNeedsBuild();
      if (_suggestionScrollController.hasClients) {
        final target = (_highlightIndex * 44.0).clamp(
          0.0,
          _suggestionScrollController.position.maxScrollExtent,
        );
        _suggestionScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// 应用选中的补全候选。
  /// 命令类 / adb 类：替换整行输入（filterPrefix 为整行）；
  /// 包名 / 权限类：替换当前 token（currentToken）。
  void _applySuggestion(ShellSuggestion s) {
    final text = _textController.text;
    final ctx = detectSuggestionContext(text);
    String newText;
    if (ctx.type == ShellSuggestionType.command ||
        ctx.type == ShellSuggestionType.adb) {
      final leading = text.length - text.trimLeft().length;
      newText = text.substring(0, leading) + s.text;
    } else {
      final parts = text.split(' ');
      if (parts.isEmpty) {
        newText = s.text;
      } else {
        parts[parts.length - 1] = s.text;
        newText = parts.join(' ');
      }
    }
    _suppressSuggestionRefresh = true;
    _debounce?.cancel();
    _textController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: newText.length),
    );
    _hideSuggestions();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // 用户手动按键后恢复正常补全
    if (_suppressSuggestionRefresh) {
      _suppressSuggestionRefresh = false;
    }
    final overlayVisible =
        _suggestionOverlay != null && _suggestions.isNotEmpty;
    if (!overlayVisible) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _hideSuggestions();
      return KeyEventResult.handled;
    }
    if ((event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.tab) &&
        _highlightIndex >= 0) {
      _applySuggestion(_suggestions[_highlightIndex]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _loadPrefs() async {
    final savedMainConfig = await Db.getMainConfig();
    ref.read(configScreenConfig.notifier).setConfig(savedMainConfig);
  }

  void _loadCommandExamples() async {
    final jsonString =
        await rootBundle.loadString("assets/command_examples.json");
    List<CommandExample> list = (jsonDecode(jsonString) as List<dynamic>)
        .map((json) => CommandExample.fromJson(json as Map<String, dynamic>))
        .toList();
    setState(() {
      commandExamples = list;
    });
  }

  void _refreshCommands() {
    _loadCommandExamples();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Refreshing commands successfully!'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _toggleShowDevices() async {
    refreshDeviceList(ref, printOutput: true);
  }

  /// 将用户输入的命令字符串转换为 ADB 命令参数列表。
  List<String> commandInputToArgs(String text) {
    if (text.contains('shell')) {
      return [
        ...text.split("shell ")[0].split(" ").where((arg) => arg.isNotEmpty), 
        'shell',
        text.split("shell ")[1].trim(),
        ];
    }
    return text.split(" ").where((arg) => arg.isNotEmpty).toList();
  }

  Future<void> _toggleExecute(String text) async {
    String command = text;
    if (command.isEmpty) {
      return;
    }
    command = command.trim();
    command = command.replaceAll(RegExp('^adb'), '');
    command = command.replaceAll('\n', '');
    var args = commandInputToArgs(command);

    var selectedDevice = ref.read(selectedDeviceProvider);
    if (selectedDevice != null) {
      args = ['-s', selectedDevice.serialNumber, ...args];
    }

    await ADBUtils.runCmd(args);
  }

  // execute example command
  Future<void> _toggleEgCommand(CommandExample commandModel) async {
    String command = commandModel.args;
    if (command.isEmpty) {
      return;
    }
    var args = commandInputToArgs(command);

    var selectedDevice = ref.read(selectedDeviceProvider);
    if (commandModel.needDevice && selectedDevice != null) {
      args = ['-s', selectedDevice.serialNumber, ...args];
    }

    await ADBUtils.runCmd(args);
  }

  /// 重跑日志里的某条命令：复用与 Execute 相同的解析 + 执行流程，
  /// 命令串里已固化的 `-s <serial>` 不再叠加当前选中设备。
  Future<void> _rerunCommand(String fullCmd) async {
    await _toggleExecute(fullCmd);
  }

  /// 回填：把日志命令填回输入框并聚焦，用户可修改后再按 Execute。
  void _fillCommand(String fullCmd) {
    _textController.value = TextEditingValue(
      text: fullCmd,
      selection: TextSelection.collapsed(offset: fullCmd.length),
    );
    _commandFocusNode.requestFocus();
  }

  void onClear() {
    ref.read(outputTextProvider).clear();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ScrcpyOptionForm(),
        const SizedBox(height: 10.0),
        Focus(
          onKeyEvent: _handleKeyEvent,
          child: TextField(
            focusNode: _commandFocusNode,
            keyboardType: TextInputType.multiline,
            maxLines: null,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: 'Enter Command',
              suffixIcon: IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () {
                  _textController.clear();
                },
              ),
            ),
            controller: _textController,
          ),
        ),
        // 命令预览
        () {
          final selectedDevice = ref.watch(selectedDeviceProvider);
          final preview = _buildPreviewCommand(selectedDevice);
          if (preview.isEmpty) return const SizedBox.shrink();
          final colorScheme = Theme.of(context).colorScheme;
          return CompositedTransformTarget(
            link: _previewLayerLink,
            child: Container(
              key: _previewKey,
              width: double.infinity,
              margin: const EdgeInsets.only(top: 4.0),
              padding:
                  const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
              decoration: BoxDecoration(
                color:
                    colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(8.0),
                border: Border.all(
                  color: colorScheme.outlineVariant,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.terminal_rounded,
                          size: 14, color: colorScheme.primary),
                      const SizedBox(width: 4),
                      Text(
                        'Preview',
                        style: TextStyle(
                          fontSize: 11,
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    preview,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        }(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('eg: '),
            Expanded(
              child: Wrap(children: [
                // 显示前四个命令示例
                for (final commandModel in commandExamples.take(4))
                  ClickableText(
                    example: commandModel,
                    onTap: () {
                      _toggleEgCommand(commandModel);
                    },
                  ),
              ]),
            ),
            // 如果命令示例数量超过四个，显示自定义组件
            if (commandExamples.length > 4)
              RemainingCommandsTooltip(
                remainingCommands: commandExamples.skip(4).toList(),
                onTap: _toggleEgCommand,
              ),
            IconButton(
              icon: const Icon(Icons.refresh),
              color: Theme.of(context).colorScheme.primary,
              onPressed: _refreshCommands, // 点击按钮时调用刷新方法
              tooltip:
                  'Refresh Commands List from assets/command_examples.json',
            ),
          ],
        ),
        const SizedBox(height: 10.0),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Tooltip(
                  message: 'Refresh the list of connected ADB devices',
                  child: ElevatedButton(
                    onPressed: _toggleShowDevices,
                    child: const Text('Show Devices'),
                  ),
                ),
                const SizedBox(width: 10.0),
                Tooltip(
                  message: _textController.text.trim().isEmpty
                      ? 'Enter a command first'
                      : 'Execute the previewed ADB command',
                  child: ElevatedButton(
                    onPressed: _textController.text.trim().isEmpty
                        ? null
                        : () {
                            _toggleExecute(_textController.text);
                          },
                    child: const Text('Execute'),
                  ),
                ),
              ],
            ),
            Tooltip(
              message: 'Clear all output text',
              child: ElevatedButton(
                onPressed: onClear,
                child: const Text('Clear'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10.0),
        Expanded(
          child: OutputView(
            onRerun: _rerunCommand,
            onFill: _fillCommand,
          ),
        ),
      ],
    );
  }
}

/// 补全候选项条目
class _SuggestionTile extends StatelessWidget {
  final ShellSuggestion suggestion;
  final bool highlighted;
  final String? description;
  final VoidCallback onTap;

  const _SuggestionTile({
    required this.suggestion,
    required this.highlighted,
    required this.description,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final IconData icon = switch (suggestion.type) {
      ShellSuggestionType.command => Icons.terminal_rounded,
      ShellSuggestionType.adb => Icons.devices_rounded,
      ShellSuggestionType.package => Icons.apps_rounded,
      ShellSuggestionType.permission => Icons.shield_rounded,
    };
    return InkWell(
      onTap: onTap,
      child: Container(
        color: highlighted
            ? colorScheme.primaryContainer.withValues(alpha: 0.6)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 16, color: colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    suggestion.text,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12.5,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (description != null && description!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        description!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
