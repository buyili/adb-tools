import 'package:adb_tools/providers/app_provider.dart';
import 'package:adb_tools/utils/dialog_utils.dart';
import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart' as fp;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/device_list_provider.dart';
import '../../../utils/adb_utils.dart';

class ApkDragTarget extends ConsumerStatefulWidget {
  const ApkDragTarget({
    super.key,
  });

  @override
  ConsumerState<ApkDragTarget> createState() => _ApkDragTargetState();
}

class _ApkDragTargetState extends ConsumerState<ApkDragTarget> {
  bool _dragging = false;

  void _onDropDone(DropDoneDetails details) async {
    var list = ref.read(filesProvider);
    var files = details.files.where((file) {
      return !list.any((item) {
        return item.path == file.path;
      });
    }).toList();
    if (files.isEmpty) {
      DialogUtils.showInfoDialog(
        "No new APK files were dropped",
        "You can only drop APK files that are not already selected",
      );
      return;
    }
    ref.read(filesProvider.notifier).state = [
      ...ref.read(filesProvider),
      ...files
    ];
  }

  // install apk to device
  void _toggleInstall() {
    var list = ref.read(filesProvider);
    ADBUtils.install(ref.read(selectedDeviceProvider), list);
  }

  // push files to device
  void _togglePushFiles() {
    var list = ref.read(filesProvider);
    ADBUtils.push(ref.read(selectedDeviceProvider), list);
  }

  // clear all files
  void _toggleClearAll() {
    ref.read(filesProvider.notifier).state = [];
  }

  // 弹出文件选择器，多选
  Future<void> _pickFiles() async {
    final result = await fp.FilePicker.pickFiles(allowMultiple: true);
    if (result == null || result.files.isEmpty) return;
    final existing = ref.read(filesProvider);
    final newFiles = <XFile>[];
    for (final file in result.files) {
      if (file.path == null) continue;
      final xfile = XFile(file.path!);
      if (!existing.any((e) => e.path == xfile.path) &&
          !newFiles.any((e) => e.path == xfile.path)) {
        newFiles.add(xfile);
      }
    }
    if (newFiles.isEmpty) {
      if (mounted) {
        DialogUtils.showInfoDialog(
          "No new files selected",
          "所选文件已在列表中",
        );
      }
      return;
    }
    ref.read(filesProvider.notifier).state = [...existing, ...newFiles];
  }

  @override
  Widget build(BuildContext context) {
    var selectedDevice = ref.watch(selectedDeviceProvider);
    bool isSelectedDevice = (selectedDevice != null);
    var list = ref.watch(filesProvider);
    var isSelectedDeviceAndFiles = (selectedDevice != null && list.isNotEmpty);

    return DropTarget(
      onDragDone: _onDropDone,
      onDragEntered: (detail) {
        setState(() {
          _dragging = true;
        });
      },
      onDragExited: (detail) {
        setState(() {
          _dragging = false;
        });
      },
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Selected device:",
                  ),
                  Text(
                    selectedDevice?.serialNumber ?? "None",
                  ),
                ],
              ),
              Flexible(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.end,
                  children: [
                    Tooltip(
                      message: isSelectedDeviceAndFiles
                          ? '安装列表中所有文件'
                          : '请先选择设备并添加文件',
                      child: FilledButton(
                        onPressed: isSelectedDeviceAndFiles ? _toggleInstall : null,
                        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                        child: const Text("Install"),
                      ),
                    ),
                    Tooltip(
                      message: isSelectedDeviceAndFiles
                          ? '推送列表中所有文件'
                          : '请先选择设备并添加文件',
                      child: FilledButton(
                        onPressed:
                            isSelectedDeviceAndFiles ? _togglePushFiles : null,
                        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                        child: const Text("Push"),
                      ),
                    ),
                    Tooltip(
                      message: (list.isNotEmpty) ? '清空文件列表' : '列表已空',
                      child: FilledButton(
                        onPressed: (list.isNotEmpty) ? _toggleClearAll : null,
                        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                        child: const Text("Clear All"),
                      ),
                    ),
                    Tooltip(
                      message: '从本地选择文件添加到列表',
                      child: OutlinedButton.icon(
                        onPressed: _pickFiles,
                        style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                        icon: const Icon(Icons.file_open, size: 16),
                        label: const Text("选择文件"),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey, width: 1),
                borderRadius: const BorderRadius.all(Radius.circular(8.0)),
                color: _dragging
                    ? Colors.black26
                    : Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
              ),
              child: list.isEmpty
                  // 空态只有中间的提示块可点：整块面板可点会把四周空白也变成
                  // 「添加文件」热区，容易误触。Center 提到最外层，热区落在
                  // 提示块的范围里。
                  // 提示块带一圈描边，让可点的投放区有明确边界；颜色比外层框淡一档，
                  // 免得框套框内外一样重。边框内侧即热区，外圈留白只接拖放。
                  ? Center(
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _pickFiles,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 28, vertical: 20),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outline
                                    .withValues(alpha: 0.6),
                                width: 1,
                              ),
                              borderRadius:
                                  const BorderRadius.all(Radius.circular(8.0)),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.add,
                                    size: 48, color: Colors.grey.shade500),
                                const SizedBox(height: 8),
                                Text(
                                  "Drag and drop files here",
                                  style: TextStyle(color: Colors.grey.shade600),
                                ),
                                Text(
                                  "or click to select",
                                  style: TextStyle(color: Colors.grey.shade600),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, index) {
                        return FileListItem(
                          file: list[index],
                          selectedDevice: selectedDevice,
                          onInstall: isSelectedDevice
                              ? () => ADBUtils.install(selectedDevice, [list[index]])
                              : null,
                          onPush: isSelectedDevice
                              ? () => ADBUtils.push(selectedDevice, [list[index]])
                              : null,
                          onDelete: () {
                            setState(() {
                              list.removeAt(index);
                            });
                          },
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class FileListItem extends StatelessWidget {
  const FileListItem({
    super.key,
    required this.file,
    this.selectedDevice,
    this.onInstall,
    this.onPush,
    this.onDelete,
  });
  final XFile file;
  final dynamic selectedDevice;
  final Function()? onInstall;
  final Function()? onPush;
  final Function()? onDelete;

  @override
  Widget build(BuildContext context) {
    final hasDevice = selectedDevice != null;
    return Padding(
      padding: const EdgeInsets.only(left: 10.0, top: 4.0, bottom: 4.0, right: 8),
      child: Row(
        children: [
          const Icon(Icons.insert_drive_file, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
                  style: const TextStyle(fontSize: 14),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  file.path,
                  style: const TextStyle(fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Tooltip(
            message: hasDevice ? 'Install' : '请先选择设备',
            child: IconButton(
              iconSize: 20,
              onPressed: onInstall,
              icon: const Icon(Icons.install_mobile),
            ),
          ),
          Tooltip(
            message: hasDevice ? 'Push' : '请先选择设备',
            child: IconButton(
              iconSize: 20,
              onPressed: onPush,
              icon: const Icon(Icons.upload_file),
            ),
          ),
          IconButton(
            iconSize: 20,
            icon: const Icon(Icons.delete, color: Colors.red),
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}
