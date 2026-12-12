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

  Device({
    this.serialNumber = '',
    this.product,
    this.model,
    this.device,
    this.transportId,
    this.brand,
    this.marketName,
    this.customName,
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
    );
  }

  @override
  String toString() {
    return 'Device{serialNumber: $serialNumber, product: $product, model: $model, device: $device, transportId: $transportId, brand: $brand, marketName: $marketName, customName: $customName}';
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
      ..name = name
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
