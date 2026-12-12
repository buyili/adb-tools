import 'package:adb_tools/models/device.dart';

/// 设备展示名的统一入口，避免列表、改名对话框、提示文案各写一套优先级。
///
/// 优先级：自定义名称 > 设备真实名称 > 序列号

/// 设备真实名称（品牌 + 市场名 / 型号），不含用户自定义名称。
///
/// 逐层回退：brand+marketName → brand+model → marketName → model → product-model
String deviceRealName(Device device) {
  final brand = device.brand;
  final marketName = device.marketName;
  final model = device.model;
  final product = device.product;

  // 1. brand + marketName（最佳组合）
  if (brand != null &&
      brand.isNotEmpty &&
      marketName != null &&
      marketName.isNotEmpty) {
    // 避免重复（如 marketName 已包含 brand）
    if (marketName.toLowerCase().startsWith(brand.toLowerCase())) {
      return marketName;
    }
    return '$brand $marketName';
  }

  // 2. brand + model
  if (brand != null && brand.isNotEmpty && model != null && model.isNotEmpty) {
    if (model.toLowerCase().startsWith(brand.toLowerCase())) {
      return model;
    }
    return '$brand $model';
  }

  // 3. 单独 marketName
  if (marketName != null && marketName.isNotEmpty) {
    return marketName;
  }

  // 4. 单独 model
  if (model != null && model.isNotEmpty) {
    return model;
  }

  // 5. 回退到 product-model 格式
  if (product != null && product.isNotEmpty) {
    return (model != null && model.isNotEmpty) ? '$product-$model' : product;
  }

  return '';
}

/// 是否有可用的自定义名称
bool hasCustomName(Device device) {
  final name = device.customName;
  return name != null && name.trim().isNotEmpty;
}

/// 列表里展示的名称：有自定义名称就用它，否则用设备真实名称。
String deviceDisplayName(Device device) {
  if (hasCustomName(device)) {
    return device.customName!.trim();
  }
  return deviceRealName(device);
}

/// 改名输入框的预填值：自定义名称 > 设备名称（真实名称）> 序列号
String deviceNameInputInitialValue(Device device) {
  if (hasCustomName(device)) {
    return device.customName!.trim();
  }
  final realName = deviceRealName(device);
  return realName.isNotEmpty ? realName : device.serialNumber;
}
