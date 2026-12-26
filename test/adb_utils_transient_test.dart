// adb 瞬时失败的识别：决定「要不要再跑一次」。
// 放到 Flutter 项目的 test/ 目录，执行 flutter test。

import 'package:adb_tools/utils/adb_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ADBUtils.isTransient', () {
    // 真机实测：adb 起不来时客户端就是这三行。
    test('server 起不来算瞬时失败', () {
      const text = '* daemon not running; starting now at tcp:5037\n'
          'could not read ok from ADB Server\n'
          '* failed to start daemon\n'
          'adb.exe: failed to check server version: cannot connect to daemon';
      expect(ADBUtils.isTransient(text), isTrue);
    });

    test('设备不在不算瞬时失败', () {
      expect(
        ADBUtils.isTransient("adb: error: device '192.168.1.112:5555' not found"),
        isFalse,
      );
    });

    test('超时文案不算瞬时失败', () {
      // 超时是「server 不应答」，重试一次也一样，交给下一轮轮询
      expect(
        ADBUtils.isTransient('命令超时（6s），已强制结束：adb devices -l'),
        isFalse,
      );
    });

    test('正常输出不算瞬时失败', () {
      expect(ADBUtils.isTransient('List of devices attached\n'), isFalse);
    });
  });
}
