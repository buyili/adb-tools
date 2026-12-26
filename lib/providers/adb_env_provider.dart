import 'package:adb_tools/models/adb_env.dart';
import 'package:adb_tools/utils/adb_env.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 「ADB 环境」面板的状态：最近一次检测结果 + 是否正在检测 + 当前选定的 adb。
///
/// 面板和左下角入口按钮共用这一份状态，切换后两边同时更新。
class AdbEnvState {
  const AdbEnvState({
    this.report,
    this.scanning = false,
    this.pinnedPath,
  });

  final AdbEnvReport? report;

  final bool scanning;

  /// 手动指定的 adb 绝对路径；null / 空表示自动（PATH）
  final String? pinnedPath;

  bool get isPinned => (pinnedPath ?? '').isNotEmpty;

  String get label => isPinned ? pinnedPath! : '自动（PATH 中的 adb）';

  AdbEnvState withScanning(bool value) => AdbEnvState(
        report: report,
        scanning: value,
        pinnedPath: pinnedPath,
      );

  AdbEnvState withPinned(String? value) => AdbEnvState(
        report: report,
        scanning: scanning,
        pinnedPath: value,
      );

  AdbEnvState withReport(AdbEnvReport? value) => AdbEnvState(
        report: value,
        scanning: scanning,
        pinnedPath: value?.pinnedPath ?? pinnedPath,
      );
}

class AdbEnvNotifier extends Notifier<AdbEnvState> {
  @override
  AdbEnvState build() {
    return AdbEnvState(pinnedPath: AdbEnv.pinnedPath);
  }

  /// 扫一遍环境。面板打开时调用，重复点击会直接忽略。
  Future<void> scan() async {
    if (state.scanning) return;
    state = state.withScanning(true);
    try {
      final report = await AdbEnv.scan();
      state = state.withScanning(false).withReport(report);
    } catch (_) {
      // 检测本身失败不该把面板搞成空白，保留上一次的结果
      state = state.withScanning(false);
    }
  }

  /// 切换要用的 adb；[path] 为空表示回到自动。返回 false 表示文件不可用。
  Future<bool> pin(String? path) async {
    final ok = await AdbEnv.pin(path);
    if (ok) state = state.withPinned(AdbEnv.pinnedPath);
    return ok;
  }

  /// 加入手动添加的路径，并立刻重扫（新条目的版本号要一起探出来）
  Future<void> addManualPath(String path) async {
    await AdbEnv.addExtraPath(path);
    await scan();
  }

  Future<void> removeManualPath(String path) async {
    await AdbEnv.removeExtraPath(path);
    state = state.withPinned(AdbEnv.pinnedPath);
    await scan();
  }

  /// 用当前 client 重启 adb server，重启后重扫一次拿到新的 server 版本
  Future<bool> restartServer() async {
    final ok = await AdbEnv.restartServer();
    await scan();
    return ok;
  }
}

final adbEnvProvider = NotifierProvider<AdbEnvNotifier, AdbEnvState>(
  () => AdbEnvNotifier(),
);
