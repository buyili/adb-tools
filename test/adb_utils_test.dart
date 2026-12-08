import 'dart:convert';
import 'dart:io';

import 'package:adb_tools/utils/adb_utils.dart';
import 'package:adb_tools/utils/cmd_plus_wrap.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() async {
  test('测试 ADBUtils.runCmd', () async {
    final result = await ADBUtils.runCmd(['shell', 'dumpsys activity activities | grep -E \'ResumedActivity|topResumedActivity\'']);
    if (kDebugMode) {
      print(result.output);
    }
    expect(result.output, contains('topResumedActivity=ActivityRecord'));
    expect(result.output, contains('ResumedActivity: ActivityRecord'));
  });

  test('测试 CmdPlusWrap.run', () async {
    final cmdPlus = CmdPlusWrap();
    final result = await cmdPlus.run('adb', ['shell', 'dumpsys activity activities | grep -E \'ResumedActivity|topResumedActivity\'']);
    if (kDebugMode) {
      print(result.output);
    }
    expect(result.output, contains('topResumedActivity=ActivityRecord'));
    expect(result.output, contains('ResumedActivity: ActivityRecord'));
  });

  test('测试 Process.run', () async {
    final result = await Process.run(
      'adb',
      ['shell', 'dumpsys activity activities | grep -E \'ResumedActivity|topResumedActivity\''],
      runInShell: true,
      stdoutEncoding: null, // 获取原始字节
      stderrEncoding: null,
    );

    // 容错解码，允许非法字节
    final output = utf8.decode(result.stdout as List<int>, allowMalformed: true);
    if (kDebugMode) {
      print(output);
    }
    expect(output, contains('topResumedActivity=ActivityRecord'));
    expect(output, contains('ResumedActivity: ActivityRecord'));
  });

  test('测试 Process.run 2', () async {
    final result = await Process.run(
      'adb',
      ['shell', 'dumpsys activity activities | grep -E \'ResumedActivity|topResumedActivity\''],
      runInShell: true,
      stdoutEncoding: utf8, // 获取原始字节
      stderrEncoding: utf8,
    );

    if (kDebugMode) {
      print(result.stdout);
    }
    expect(result.stdout, contains('topResumedActivity=ActivityRecord'));
    expect(result.stdout, contains('ResumedActivity: ActivityRecord'));
  });
}