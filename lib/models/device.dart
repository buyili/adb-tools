import 'dart:convert';

class Device {

  String serialNumber = '';
  String? product;
  String? model;
  String? device;
  String? transportId;
  String? brand;
  String? marketName;

  /// 用户自定义的设备名称。为空表示未自定义，展示时回退到设备真实名称。
  String? customName;

  /// 设备硬件标识（ro.serialno / ro.boot.serialno / android_id），
  /// WiFi 连接时地址会变，这个值不变，用来判断是不是同一台设备。
  String? hardwareId;

  /// 最近一次成功连接的时间戳（毫秒）
  int? lastSeenAt;

  /// 历史记录的唯一键：优先硬件标识，读不到时退回连接地址
  String get identityKey =>
      (hardwareId != null && hardwareId!.isNotEmpty) ? hardwareId! : serialNumber;

  /// 是否指向同一台设备。双方都有硬件标识时以它为准，否则退回地址比较。
  bool isSameDevice(Device other) {
    final mine = hardwareId;
    final theirs = other.hardwareId;
    if (mine != null && mine.isNotEmpty && theirs != null && theirs.isNotEmpty) {
      return mine == theirs;
    }
    return serialNumber == other.serialNumber;
  }

  Device({
    this.serialNumber = '',
    this.product,
    this.model,
    this.device,
    this.transportId,
    this.brand,
    this.marketName,
    this.customName,
    this.hardwareId,
    this.lastSeenAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'serialNumber': serialNumber,
      'product': product,
      'model': model,
      'device': device,
      'transportId': transportId,
      'brand': brand,
      'marketName': marketName,
      'customName': customName,
      'hardwareId': hardwareId,
      'lastSeenAt': lastSeenAt,
    };
  }

  factory Device.fromMap(Map<String, dynamic> map) {
    return Device(
      serialNumber: map['serialNumber']?.toString() ?? '',
      product: map['product']?.toString(),
      model: map['model']?.toString(),
      device: map['device']?.toString(),
      transportId: map['transportId']?.toString(),
      brand: map['brand']?.toString(),
      marketName: map['marketName']?.toString(),
      customName: map['customName']?.toString(),
      hardwareId: map['hardwareId']?.toString(),
      lastSeenAt: int.tryParse(map['lastSeenAt']?.toString() ?? ''),
    );
  }

  String toJson() => json.encode(toMap());

  factory Device.fromJson(String source) =>
      Device.fromMap(json.decode(source) as Map<String, dynamic>);

  Device copyWith({
    String? serialNumber,
    String? product,
    String? model,
    String? device,
    String? transportId,
    String? brand,
    String? marketName,
    String? customName,
    String? hardwareId,
    int? lastSeenAt,
  }) {
    return Device(
      serialNumber: serialNumber ?? this.serialNumber,
      product: product ?? this.product,
      model: model ?? this.model,
      device: device ?? this.device,
      transportId: transportId ?? this.transportId,
      brand: brand ?? this.brand,
      marketName: marketName ?? this.marketName,
      customName: customName ?? this.customName,
      hardwareId: hardwareId ?? this.hardwareId,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    );
  }

  @override
  String toString() {
    return 'Device{serialNumber: $serialNumber, product: $product, model: $model, device: $device, transportId: $transportId, brand: $brand, marketName: $marketName, customName: $customName, hardwareId: $hardwareId, lastSeenAt: $lastSeenAt}';
  }
}

enum DeviceState {
  offline(name: 'offline'),
  device(name: 'device'),
  noDevice(name: 'no device');

  const DeviceState({required this.name});

  final String name;
}

class DeviceInfo extends Device {
  String? state;
  String? name;
  bool wifi = false;
  bool connected = false;
  bool isTitle = false;
  bool isHistory = false;

  /// mDNS 发现的完整服务实例名（如 `adb-bb0c022c-Pj0nX2`），只有 mDNS 行有值。
  /// 只用于界面展示，不落库：挂在 ip:port 下方当副标题。
  String? mdnsServiceName;

  static DeviceInfo fromDevice(Device device) {
    return DeviceInfo()
      ..serialNumber = device.serialNumber
      ..product = device.product
      ..model = device.model
      ..device = device.device
      ..transportId = device.transportId
      ..brand = device.brand
      ..marketName = device.marketName
      ..customName = device.customName
      ..hardwareId = device.hardwareId
      ..lastSeenAt = device.lastSeenAt
      ..wifi = true
      ..isHistory = true;
  }

  DeviceInfo clone() {
    return DeviceInfo()
      ..serialNumber = serialNumber
      ..state = state
      ..product = product
      ..model = model
      ..device = device
      ..transportId = transportId
      ..brand = brand
      ..marketName = marketName
      ..customName = customName
      ..hardwareId = hardwareId
      ..lastSeenAt = lastSeenAt
      ..name = name
      ..mdnsServiceName = mdnsServiceName
      ..wifi = wifi
      ..connected = connected
      ..isTitle = isTitle
      ..isHistory = isHistory;
  }

  @override
  String toString() {
    return '${super.toString()}'
        ' DeviceInfo{state: $state, name: $name, wifi: $wifi, connected: $connected, isTitle: $isTitle}, isHistory: $isHistory}';
  }
}
