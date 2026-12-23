import 'dart:io';

import 'package:flutter/foundation.dart';

/// Windows 右键菜单管理工具。
///
/// 通过注册表在 HKCR\*\shell 下注册菜单项，适用于所有文件类型。
/// 点击后启动 ADBTools.exe 并将文件作为命令行参数传入。
///
/// Debug 与 Release 使用**各自独立的注册表 key**，互不覆盖、可以共存：
///
/// | 构建模式 | 注册表 key | 菜单显示名 |
/// |---------|-----------|-----------|
/// | Debug   | ADBTools_Debug | 使用 ADBTools (Debug) 打开 |
/// | Release | ADBTools       | 使用 ADBTools 打开 |
///
/// 这样开发调试时的临时 exe 和发布版 exe 各自管理自己的右键菜单，
/// 不会因切换构建模式而互相覆盖。
class ShellMenuUtils {
  ShellMenuUtils._();

  /// Debug 构建的注册表 key（加后缀区分）。
  static const String _debugKeyName = 'ADBTools_Debug';

  /// Release 构建的注册表 key（正式名）。
  static const String _releaseKeyName = 'ADBTools';

  /// 当前构建使用的注册表 key。
  static String get keyName => kDebugMode ? _debugKeyName : _releaseKeyName;

  /// 右键菜单的注册表根路径。
  ///
  /// HKCR 映射到 HKCU\Software\Classes + HKLM\Software\Classes，
  /// 写 HKCU 不需要管理员权限。
  static String get regBase =>
      'HKEY_CURRENT_USER\\Software\\Classes\\*\\shell\\$keyName';

  /// 菜单名称（右键显示的文字）。
  static String get menuLabel =>
      kDebugMode ? '使用 ADBTools (Debug) 打开' : '使用 ADBTools 打开';

  /// 菜单下的 command 子键（存储实际执行命令）。
  static String get _commandKey => '$regBase\\command';

  /// 旧版本错误写入的 Icon **子键**路径。
  ///
  /// Explorer 只读菜单项主键下名为 `Icon` 的 REG_SZ 值，不读同名子键的默认值，
  /// 所以旧写法在 Win11 上不显示图标。安装时顺手删掉这个遗留子键。
  static String get _legacyIconKey => '$regBase\\Icon';

  /// 图标值的名称（菜单项主键下的**命名值**，不是子键）。
  static const String _iconValueName = 'Icon';

  /// 当前构建模式的友好名称，用于 UI 展示。
  static String get buildModeLabel => kDebugMode ? 'Debug' : 'Release';

  /// 获取当前 EXE 的完整路径（带引号，用于注册表 command 值）。
  static String get _quotedExePath => '"${Platform.resolvedExecutable}"';

  /// 获取 command 值格式：`"ADBTools.exe" "%1"`。
  /// `%1` 是 Windows Shell 自动替换为右键点击的文件路径。
  static String get _commandValue => '$_quotedExePath "%1"';

  /// 图标值格式：`"<exe>",0`。
  ///
  /// 引号只包路径，逗号与图标序号在引号外；`0` 表示取 exe 内第 1 个图标资源。
  static String get _iconValue => '"${Platform.resolvedExecutable}",0';

  /// 检查**当前构建模式**对应的右键菜单是否已注册。
  static Future<bool> isInstalled() async {
    final result = await Process.run('reg', [
      'query',
      regBase,
      '/f',
      menuLabel,
      '/v',
      '',
    ]);
    return result.exitCode == 0 &&
        result.stdout.toString().contains(menuLabel);
  }

  /// 获取**当前构建模式**注册表中存储的 command 值（即 EXE 路径）。
  ///
  /// 用于判断菜单是否需要更新（EXE 路径变化）。
  static Future<String?> getInstalledPath() async {
    final result = await Process.run('reg', [
      'query',
      _commandKey,
      '/ve',
    ]);
    if (result.exitCode != 0) return null;

    final output = result.stdout.toString();
    final lines = output.split('\r\n');
    for (final line in lines) {
      if (line.trim().startsWith('(默认)') || line.trim().startsWith('(Default)')) {
        final parts = line.trim().split(RegExp(r'\s{2,}'));
        if (parts.length >= 3) {
          final value = parts.last;
          final match = RegExp(r'"([^"]+)"').firstMatch(value);
          if (match != null) return match.group(1);
          return value;
        }
      }
    }
    return null;
  }

  /// 安装（注册）**当前构建模式**的右键菜单。
  ///
  /// Debug 写入 ADBTools_Debug，Release 写入 ADBTools，互不影响。
  static Future<bool> install() async {
    final labelResult = await Process.run('reg', [
      'add',
      regBase,
      '/ve',
      '/t',
      'REG_SZ',
      '/d',
      menuLabel,
      '/f',
    ]);
    if (labelResult.exitCode != 0) return false;

    // 清掉旧版本错误写入的 Icon 子键（不存在时失败，忽略）。
    await Process.run('reg', ['delete', _legacyIconKey, '/f']);

    final iconResult = await Process.run('reg', [
      'add',
      regBase,
      '/v',
      _iconValueName,
      '/t',
      'REG_SZ',
      '/d',
      _iconValue,
      '/f',
    ]);
    if (iconResult.exitCode != 0) return false;

    final cmdResult = await Process.run('reg', [
      'add',
      _commandKey,
      '/ve',
      '/t',
      'REG_SZ',
      '/d',
      _commandValue,
      '/f',
    ]);

    return cmdResult.exitCode == 0;
  }

  /// 卸载（删除）**当前构建模式**的右键菜单。
  static Future<bool> uninstall() async {
    final result = await Process.run('reg', [
      'delete',
      regBase,
      '/f',
    ]);
    return result.exitCode == 0;
  }

  /// 列出当前系统中 ADBTools 已注册的**所有**右键菜单（Debug + Release）。
  ///
  /// 返回 Map<构建模式标签, 菜单显示名>，用于 UI 展示和清理。
  static Future<Map<String, String>> listAll() async {
    final result = <String, String>{};
    for (final entry in [
      _debugKeyName,
      _releaseKeyName,
    ]) {
      final regBase =
          'HKEY_CURRENT_USER\\Software\\Classes\\*\\shell\\$entry';
      final query = await Process.run('reg', ['query', regBase, '/ve']);
      if (query.exitCode == 0) {
        final modeLabel = entry == _debugKeyName ? 'Debug' : 'Release';
        final displayName = entry == _debugKeyName
            ? '使用 ADBTools (Debug) 打开'
            : '使用 ADBTools 打开';
        result[modeLabel] = displayName;
      }
    }
    return result;
  }
}
