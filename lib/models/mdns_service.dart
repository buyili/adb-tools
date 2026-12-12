/// 一条 mDNS 发现的无线调试服务，对应 `adb mdns services` 输出的每一行。
///
/// 形如：`adb-bb0c022c-Pj0nX2	_adb-tls-connect._tcp	192.168.1.116:40867`
/// 服务名第二段就是手机序列号，可以直接当设备身份用。
class MdnsService {
  /// 完整服务名，如 `adb-bb0c022c-Pj0nX2`
  final String name;

  /// 服务类型，`_adb-tls-connect._tcp`（无线调试）或 `_adb-tcp._tcp`（adb tcpip）
  final String type;

  /// 连接地址，如 `192.168.1.116:40867`
  final String address;

  /// 从服务名解析出的手机序列号，解析不出为 null
  final String? deviceSerial;

  const MdnsService({
    required this.name,
    required this.type,
    required this.address,
    this.deviceSerial,
  });

  /// 服务名格式为 `adb-<序列号>-<随机后缀>`，取第一段作为序列号
  static String? parseSerial(String name) {
    if (!name.startsWith('adb-')) return null;
    final rest = name.substring(4);
    final dash = rest.indexOf('-');
    final serial = dash == -1 ? rest : rest.substring(0, dash);
    return serial.isEmpty ? null : serial;
  }

  /// 无线调试（tls）的服务需要手机端先完成过配对，否则 connect 会被拒绝
  bool get needsPairing => type.contains('tls');

  /// 同一台设备可能同时广播 tls / tcp 两个服务，按类型 + 地址去重
  String get key => '$type|$address';
}