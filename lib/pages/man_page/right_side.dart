import 'dart:convert';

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
  bool turnScreenOff = false;
  List<CommandExample> commandExamples = [];

  @override
  void initState() {
    super.initState();
    _textController.addListener(_onCommandChanged);
    _loadPrefs();
    _loadCommandExamples();
  }

  @override
  void dispose() {
    _textController.removeListener(_onCommandChanged);
    _textController.dispose();
    super.dispose();
  }

  void _onCommandChanged() {
    setState(() {});
  }

  /// 构建命令预览字符串，与 _toggleExecute 执行逻辑一致
  String _buildPreviewCommand(DeviceInfo? selectedDevice) {
    final text = _textController.text.trim();
    if (text.isEmpty) return '';

    var command = text.replaceAll(RegExp('^adb'), '').replaceAll('\n', '');
    var args = command.split(' ').where((arg) => arg.isNotEmpty).toList();

    var previewArgs = <String>[];
    if (selectedDevice != null) {
      previewArgs.addAll(['-s', selectedDevice.serialNumber]);
    }
    previewArgs.addAll(args);

    return 'adb ${previewArgs.join(' ')}';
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

  Future<void> _toggleExecute(String text) async {
    String command = text;
    if (command.isEmpty) {
      return;
    }
    command = command.trim();
    command = command.replaceAll(RegExp('^adb'), '');
    command = command.replaceAll('\n', '');
    var args = command.split(" ");
    args = args.where((arg) => arg.isNotEmpty).toList();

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
    var args = command.split(" ");
    args = args.where((arg) => arg.isNotEmpty).toList();

    var selectedDevice = ref.read(selectedDeviceProvider);
    if (commandModel.needDevice && selectedDevice != null) {
      args = ['-s', selectedDevice.serialNumber, ...args];
    }

    await ADBUtils.runCmd(args);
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
        TextField(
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
        // 命令预览
        () {
          final selectedDevice = ref.watch(selectedDeviceProvider);
          final preview = _buildPreviewCommand(selectedDevice);
          if (preview.isEmpty) return const SizedBox.shrink();
          final colorScheme = Theme.of(context).colorScheme;
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 4.0),
            padding:
                const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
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
                ElevatedButton(
                  onPressed: _toggleShowDevices,
                  child: const Text('Show Devices'),
                ),
                const SizedBox(width: 10.0),
                ElevatedButton(
                  onPressed: () {
                    _toggleExecute(_textController.text);
                  },
                  child: const Text('Execute'),
                ),
              ],
            ),
            ElevatedButton(
              onPressed: onClear,
              child: const Text('Clear'),
            ),
          ],
        ),
        const SizedBox(height: 10.0),
        const Expanded(
          child: OutputView(),
        ),
      ],
    );
  }
}
