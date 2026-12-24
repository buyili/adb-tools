import 'dart:math';

import 'package:adb_tools/models/mdns_service.dart';

/// 一次二维码配对用的凭据。
///
/// 手机端选「使用二维码配对设备」后，扫到的字符串是 Wi-Fi 二维码的扩展用法：
///
/// ```text
/// WIFI:T:ADB;S:<服务名>;P:<密码>;;
/// ```
///
/// 手机读到 `T:ADB` 会以 `S` 里的名字在 mDNS 上广播 `_adb-tls-pairing._tcp`，
/// `P` 就是这次配对的共享密码。所以电脑这边只要生成一对一次性的名字和密码、
/// 画成二维码、等手机广播同名服务，再跑 `adb pair <ip:端口> <密码>` 就行，
/// TLS / SPAKE2 那套握手全在 adb 里。
class QrPairTicket {
  /// mDNS 服务实例名，手机扫完会用它广播 `_adb-tls-pairing._tcp`
  final String service;

  /// 配对密码，`adb pair` 的第三个参数
  final String password;

  /// 整个二维码内容
  final String payload;

  /// 生成时间，用来算二维码还剩多久过期
  final DateTime createdAt;

  const QrPairTicket({
    required this.service,
    required this.password,
    required this.payload,
    required this.createdAt,
  });

  /// 每次点「扫码配对」都换一套新的，旧二维码立刻失效。
  factory QrPairTicket.generate() {
    final random = Random.secure();
    final service =
        'studio-${_randomText(random, 8, _lowerDigits)}';
    final password = _randomText(random, 12, _mixedDigits);
    return QrPairTicket(
      service: service,
      password: password,
      payload: 'WIFI:T:ADB;S:$service;P:$password;;',
      createdAt: DateTime.now(),
    );
  }

  /// 二维码有效期。给 2 分钟：够用户翻到手机设置里扫码，又不会挂太久。
  static const Duration lifetime = Duration(minutes: 2);

  Duration get remaining => lifetime - DateTime.now().difference(createdAt);

  bool get expired => remaining <= Duration.zero;

  static const String _lowerDigits = 'abcdefghijklmnopqrstuvwxyz0123456789';
  // 去掉了 0/O、1/I/l 这些扫码后肉眼核不对的字符
  static const String _mixedDigits =
      'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  /// 不需要密码学强度：它只活两分钟，且必须贴着屏幕给人看
  static String _randomText(Random random, int length, String alphabet) {
    final buffer = StringBuffer();
    for (var i = 0; i < length; i++) {
      buffer.write(alphabet[random.nextInt(alphabet.length)]);
    }
    return buffer.toString();
  }
}

/// 同一个服务名可能被 adb 追加 ` (2)` 这类重名后缀，比对前先统一剥掉
String normalizeMdnsName(String name) {
  return name.replaceFirst(RegExp(r'\s*\(\d+\)\s*$'), '').trim();
}

/// 在 mDNS 广播里找本张二维码对应的配对服务
MdnsService? findPairingService(
  List<MdnsService> services,
  QrPairTicket ticket,
) {
  for (final service in services) {
    if (!service.type.contains('_adb-tls-pairing')) continue;
    if (normalizeMdnsName(service.name) == ticket.service) return service;
  }
  return null;
}

/// 配对成功后找同一台设备的连接端口。
///
/// 优先按配对结果里的序列号匹配（`adb-<serial>-<随机后缀>`），
/// 手机没在 guid 里带序列号时退化成「同一个 IP 上的 tls 连接服务」。
MdnsService? findConnectService(
  List<MdnsService> services, {
  String? serial,
  String? host,
}) {
  bool isConnect(MdnsService service) =>
      service.type.contains('_adb-tls-connect') ||
      service.type.contains('_adb-tcp');

  if (serial != null && serial.isNotEmpty) {
    for (final service in services) {
      if (!isConnect(service)) continue;
      if (service.deviceSerial == serial) return service;
    }
  }

  if (host != null && host.isNotEmpty) {
    for (final service in services) {
      if (!isConnect(service)) continue;
      if (service.address.split(':').first == host) return service;
    }
  }

  return null;
}
