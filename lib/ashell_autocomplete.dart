// aShellYou 输入自动补全数据源（Flutter 移植版）
//
// 数据来源：https://github.com/DP-Hridayan/aShellYou
// 对应逻辑：ShellViewModel.suggestions + DetectSuggestionTypeUseCase
//
// 用法：
//   1. 把 ashell_autocomplete_data.json 放到 assets/，并在 pubspec.yaml 注册；
//   2. final data = await ShellAutocompleteData.load();
//   3. 输入框变化时调用 data.suggest(context, packages: 已安装包名)。
//
// 依赖：仅 flutter/services 与 dart:convert，无第三方包。

import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// 补全类型，对应 Kotlin 的 SuggestionType。
enum ShellSuggestionType { command, package, permission, adb }

/// 输入分析结果，对应 Kotlin 的 InputContext。
class ShellInputContext {
  const ShellInputContext({
    required this.fullText,
    required this.currentToken,
    required this.type,
    required this.filterPrefix,
  });

  final String fullText;
  final String currentToken;
  final ShellSuggestionType type;
  final String filterPrefix;

  @override
  String toString() =>
      'ShellInputContext(type: $type, filterPrefix: "$filterPrefix")';
}

/// 一条补全候选。
class ShellSuggestion {
  const ShellSuggestion({required this.text, required this.type, this.label});

  final String text;
  final ShellSuggestionType type;

  /// 仅包名候选使用：system / user，对应 Kotlin 的 SuggestionLabel。
  final String? label;

  @override
  String toString() => '$type: $text';
}

/// 命令示例条目，对应 Kotlin 的 CommandEntity（不含 id / 使用次数等数据库字段）。
class ShellCommandExample {
  const ShellCommandExample({
    required this.command,
    required this.description,
    this.labels = const <String>[],
  });

  final String command;
  final String description;
  final List<String> labels;

  factory ShellCommandExample.fromJson(Map<String, dynamic> json) {
    return ShellCommandExample(
      command: 'shell ' + json['command'] as String? ?? '',
      description: json['description'] as String? ?? '',
      labels: (json['labels'] as List<dynamic>? ?? const <dynamic>[])
          .map((dynamic e) => e as String)
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'command': command,
        'description': description,
        'labels': labels,
      };
}

/// 全部补全数据，一次性从 JSON 载入后常驻内存。
class ShellAutocompleteData {
  const ShellAutocompleteData({
    required this.commands,
    required this.adbCommands,
    required this.adbPermissions,
  });

  final List<ShellCommandExample> commands;
  final List<String> adbCommands;
  final List<String> adbPermissions;

  static const String defaultAssetPath =
      'assets/ashell_autocomplete_data.json';

  /// 从 assets 读取。默认走 rootBundle。
  static Future<ShellAutocompleteData> load({
    String assetPath = defaultAssetPath,
    AssetBundle? bundle,
  }) async {
    final String raw = await (bundle ?? rootBundle).loadString(assetPath);
    return ShellAutocompleteData.fromJsonString(raw);
  }

  static ShellAutocompleteData fromJsonString(String raw) {
    final Map<String, dynamic> json =
        jsonDecode(raw) as Map<String, dynamic>;
    return ShellAutocompleteData(
      commands: (json['commands'] as List<dynamic>)
          .map((dynamic e) =>
              ShellCommandExample.fromJson(e as Map<String, dynamic>))
          .toList(growable: false),
      adbCommands: (json['adbCommands'] as List<dynamic>)
          .map((dynamic e) => e as String)
          .toList(growable: false),
      adbPermissions: (json['adbPermissions'] as List<dynamic>)
          .map((dynamic e) => e as String)
          .toList(growable: false),
    );
  }

  /// 按标签筛选，例如 commandsByLabel('package')。
  List<ShellCommandExample> commandsByLabel(String label) {
    final String key = label.toLowerCase();
    return commands
        .where((ShellCommandExample c) =>
            c.labels.any((String l) => l.toLowerCase() == key))
        .toList(growable: false);
  }

  /// 统一入口：根据输入上下文给出候选，等价于 ShellViewModel.suggestions。
  ///
  /// [packages] 传设备上已安装的包名；不传时包名类候选为空。
  List<ShellSuggestion> suggest(
    ShellInputContext context, {
    Iterable<String> packages = const <String>[],
    int packageLimit = 50,
    int permissionLimit = 50,
    int commandLimit = 0, // 0 表示不限，Kotlin 侧也未限制
  }) {
    final String prefix = context.filterPrefix;
    switch (context.type) {
      case ShellSuggestionType.command:
        return _filter(
          items: commands.map((ShellCommandExample c) => c.command),
          prefix: prefix,
          type: ShellSuggestionType.command,
          limit: commandLimit,
          match: _MatchMode.contains,
          skipExactMatch: false,
        );
      case ShellSuggestionType.package:
        return _filter(
          items: packages,
          prefix: prefix,
          type: ShellSuggestionType.package,
          limit: packageLimit,
          match: _MatchMode.startsWith,
          skipExactMatch: false,
        );
      case ShellSuggestionType.permission:
        return _filter(
          items: adbPermissions,
          prefix: prefix,
          type: ShellSuggestionType.permission,
          limit: permissionLimit,
          match: _MatchMode.startsWith,
          skipExactMatch: false,
        );
      case ShellSuggestionType.adb:
        return _filter(
          items: adbCommands,
          prefix: prefix,
          type: ShellSuggestionType.adb,
          limit: commandLimit,
          match: _MatchMode.startsWith,
          skipExactMatch: true,
        );
    }
  }

  /// 统一过滤：命令用 contains，其余用 startsWith；均忽略大小写。
  static List<ShellSuggestion> _filter({
    required Iterable<String> items,
    required String prefix,
    required ShellSuggestionType type,
    required int limit,
    required _MatchMode match,
    required bool skipExactMatch,
  }) {
    final String needle = prefix.toLowerCase();
    // 命令补全在输入为空时不给建议，与 Kotlin 一致
    if (type == ShellSuggestionType.command && prefix.trim().isEmpty) {
      return const <ShellSuggestion>[];
    }
    final List<ShellSuggestion> out = <ShellSuggestion>[];
    for (final String item in items) {
      final String lower = item.toLowerCase();
      final bool hit = match == _MatchMode.contains
          ? lower.contains(needle)
          : lower.startsWith(needle);
      if (!hit) continue;
      if (skipExactMatch && lower == needle) continue;
      out.add(ShellSuggestion(text: item, type: type));
      if (limit > 0 && out.length >= limit) break;
    }
    return out;
  }
}

enum _MatchMode { contains, startsWith }

// ---------------------------------------------------------------------------
// 输入类型识别（移植自 DetectSuggestionTypeUseCase）
// ---------------------------------------------------------------------------

const String _adbToken = 'adb';
const String _androidNamespace = 'android';
const String _tokenSeparator = ' ';
const String _packageSeparator = '.';
const Set<String> _shellSubcommands = <String>{'shell', 'exec-out'};

/// 判断当前输入该补全什么，逻辑与 Kotlin 版逐步对应。
///
/// 规则要点：
/// - 以 adb 开头的行 → adb 子命令；但 adb shell / adb exec-out 之后按普通 shell 命令再判定，
///   这样包名、权限补全在 adb shell 里仍然有效。
/// - adb 判断先于点号判断，否则 192.168.1.5 这类地址会被误认成包名。
ShellInputContext detectSuggestionContext(String text) {
  if (text.trim().isEmpty) {
    return _commandContext(text, currentToken: '', filterPrefix: '');
  }
  return _adbContextOrNull(text) ?? _shellContext(text);
}

ShellInputContext _shellContext(String text) {
  final List<String> parts = text.split(_tokenSeparator);
  final String currentToken = parts.isEmpty ? '' : parts.last;

  if (currentToken.isEmpty || text.endsWith(_tokenSeparator)) {
    return _commandContext(text, currentToken: '', filterPrefix: text.trim());
  }
  if (!currentToken.contains(_packageSeparator)) {
    return _commandContext(text,
        currentToken: currentToken, filterPrefix: text.trim());
  }
  return ShellInputContext(
    fullText: text,
    currentToken: currentToken,
    type: _namespaceTypeOf(currentToken),
    filterPrefix: currentToken,
  );
}

ShellInputContext? _adbContextOrNull(String text) {
  final String trimmed = text.trimLeft();
  final List<String> tokens = trimmed.split(_tokenSeparator);
  if (tokens.isEmpty || tokens.first != _adbToken) return null;

  final String? subcommand = tokens.length > 1 ? tokens[1] : null;
  if (subcommand != null && _shellSubcommands.contains(subcommand)) {
    final String marker = '$subcommand$_tokenSeparator';
    final String remainder = trimmed.contains(marker)
        ? trimmed.substring(trimmed.indexOf(marker) + marker.length)
        : '';
    if (remainder.isNotEmpty) return detectSuggestionContext(remainder);
  }

  return ShellInputContext(
    fullText: text,
    currentToken: tokens.last,
    type: ShellSuggestionType.adb,
    filterPrefix: trimmed.trimRight(),
  );
}

ShellSuggestionType _namespaceTypeOf(String token) {
  final String firstSegment = token.split(_packageSeparator).first;
  return firstSegment.toLowerCase() == _androidNamespace
      ? ShellSuggestionType.permission
      : ShellSuggestionType.package;
}

ShellInputContext _commandContext(
  String fullText, {
  required String currentToken,
  required String filterPrefix,
}) {
  return ShellInputContext(
    fullText: fullText,
    currentToken: currentToken,
    type: ShellSuggestionType.command,
    filterPrefix: filterPrefix,
  );
}
//（注：内容由AI生成）
