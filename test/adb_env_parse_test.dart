// `adb version` 输出的解析：环境面板靠它显示 platform-tools 版本号。
// 放到 Flutter 项目的 test/ 目录，执行 flutter test。

import 'package:adb_tools/utils/adb_env.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseAdbVersionOutput', () {
    test('完整输出能解析出协议版本、platform-tools 版本和安装路径', () {
      const text = 'Android Debug Bridge version 1.0.41\n'
          'Version 36.0.2-13899861\n'
          'Installed as D:\\tools\\platform-tools\\adb.exe\n'
          'Running on Windows 10 (10.0.26100)\n';

      final parsed = parseAdbVersionOutput(text);

      expect(parsed.version, '1.0.41');
      expect(parsed.buildVersion, '36.0.2-13899861');
      expect(parsed.installedAs, r'D:\tools\platform-tools\adb.exe');
    });

    test('没有 Version 行时 platform-tools 版本为空', () {
      // 有些转发脚本/残缺文件只回第一行，界面应显示「Platform-Tools 未知」
      const text = 'Android Debug Bridge version 1.0.41\n';

      final parsed = parseAdbVersionOutput(text);

      expect(parsed.version, '1.0.41');
      expect(parsed.buildVersion, isNull);
      expect(parsed.installedAs, isNull);
    });

    test('报错文本不抛异常，三项都为空', () {
      const text = 'adb.exe: failed to check server version: '
          'cannot connect to daemon\n';

      final parsed = parseAdbVersionOutput(text);

      expect(parsed.version, isNull);
      expect(parsed.buildVersion, isNull);
      expect(parsed.installedAs, isNull);
    });
  });
}
