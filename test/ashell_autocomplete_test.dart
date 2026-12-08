// 与 Kotlin 版 DetectSuggestionTypeUseCaseTest 一一对应的测试，用来验证移植后行为一致。
// 放到 Flutter 项目的 test/ 目录，执行 flutter test。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/ashell_autocomplete.dart';

void main() {
  group('detectSuggestionContext', () {
    test('空输入要求命令补全', () {
      expect(detectSuggestionContext('').type, ShellSuggestionType.command);
    });

    test('普通命令要求命令补全', () {
      final ShellInputContext c = detectSuggestionContext('pm gra');
      expect(c.type, ShellSuggestionType.command);
      expect(c.filterPrefix, 'pm gra');
    });

    test('带点号的 token 要求包名补全', () {
      final ShellInputContext c =
          detectSuggestionContext('pm uninstall com.exam');
      expect(c.type, ShellSuggestionType.package);
      expect(c.filterPrefix, 'com.exam');
    });

    test('android 前缀的 token 要求权限补全', () {
      final ShellInputContext c =
          detectSuggestionContext('pm grant x android.permission.CAM');
      expect(c.type, ShellSuggestionType.permission);
    });

    test('只输入 adb 要求 adb 命令补全', () {
      final ShellInputContext c = detectSuggestionContext('adb');
      expect(c.type, ShellSuggestionType.adb);
      expect(c.filterPrefix, 'adb');
    });

    test('adb 子命令前缀要求 adb 命令补全', () {
      final ShellInputContext c = detectSuggestionContext('adb t');
      expect(c.type, ShellSuggestionType.adb);
      expect(c.filterPrefix, 'adb t');
    });

    test('adb connect 后的 IP 不会被当成包名', () {
      expect(detectSuggestionContext('adb connect 192.168.1.5').type,
          ShellSuggestionType.adb);
    });

    test('只是以 adb 开头的单词不算 adb 命令', () {
      expect(detectSuggestionContext('adbd').type, ShellSuggestionType.command);
    });

    test('adb shell 下传，包名补全仍生效', () {
      final ShellInputContext c =
          detectSuggestionContext('adb shell pm uninstall com.exam');
      expect(c.type, ShellSuggestionType.package);
      expect(c.filterPrefix, 'com.exam');
    });

    test('adb shell 下传，命令补全仍生效', () {
      final ShellInputContext c =
          detectSuggestionContext('adb shell pm gra');
      expect(c.type, ShellSuggestionType.command);
      expect(c.filterPrefix, 'pm gra');
    });

    test('裸 adb shell 仍要求 adb 命令补全', () {
      expect(detectSuggestionContext('adb shell').type,
          ShellSuggestionType.adb);
    });

    test('adb exec-out 下传到剩余部分', () {
      expect(detectSuggestionContext('adb exec-out screenc').type,
          ShellSuggestionType.command);
    });
  });

  group('数据文件', () {
    late ShellAutocompleteData data;

    setUpAll(() {
      final String raw =
          File('assets/ashell_autocomplete_data.json').readAsStringSync();
      data = ShellAutocompleteData.fromJsonString(raw);
    });

    test('三类数据条数与源仓库一致', () {
      expect(data.commands.length, 202);
      expect(data.adbPermissions.length, 59);
      expect(data.adbCommands.length, 20);
    });

    test('命令补全用包含匹配', () {
      final ShellSuggestion first = data
          .suggest(detectSuggestionContext('broadcas'))
          .firstWhere((ShellSuggestion s) =>
              s.text.contains('am broadcast -a <action>'));
      expect(first.type, ShellSuggestionType.command);
    });

    test('包名补全用前缀匹配且区分大小写不敏感', () {
      final List<ShellSuggestion> list = data.suggest(
        detectSuggestionContext('pm uninstall com.and'),
        packages: const <String>['com.android.settings', 'com.example.app'],
      );
      expect(list.map((ShellSuggestion s) => s.text),
          <String>['com.android.settings']);
    });

    test('权限补全返回 android.permission.*', () {
      final List<ShellSuggestion> list = data.suggest(
          detectSuggestionContext('pm grant x android.permission.CAM'));
      expect(list.first.text, startsWith('android.permission.CAM'));
    });

    test('adb 补全会排除与输入完全相同的项', () {
      final List<ShellSuggestion> list =
          data.suggest(detectSuggestionContext('adb devices'));
      expect(
        list.any((ShellSuggestion s) => s.text == 'adb devices'),
        isFalse,
      );
      expect(
        list.any((ShellSuggestion s) => s.text == 'adb devices -l'),
        isTrue,
      );
    });
  });
}
//（注：内容由AI生成）
