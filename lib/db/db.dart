import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/device.dart';
import '../models/scrcpy_related/scrcpy_config.dart';
import '../providers/config_provider.dart';
import '../utils/const.dart';
import '../utils/prefs_key.dart';

class Db {
  /*
  Theme DB
  */

  static Future<void> saveTheme(ThemeMode themeMode) async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setString(PKEY_APPTHEME, themeMode.name);
  }

  static Future<ThemeMode> getSavedTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final theme = prefs.getString(PKEY_APPTHEME) ?? "system";

    return ThemeMode.values.firstWhere((item) => item.name == theme,
        orElse: () => ThemeMode.system);
  }

  /*
  Device DB
  */

  static Future<void> saveAdbDevice(List<Device> dev) async {
    final prefs = await SharedPreferences.getInstance();
    prefs.setStringList(
        PKEY_SAVED_DEVICES, dev.map((e) => e.toJson()).toList());
    // prefs.remove(PKEY_SAVED_DEVICES);
  }

  static Future<List<Device>> getSavedAdbDevice() async {
    final prefs = await SharedPreferences.getInstance();
    // prefs.remove(PKEY_SAVED_DEVICES);
    final jsons = prefs.getStringList(PKEY_SAVED_DEVICES) ?? [];

    return jsons.map((e) => Device.fromJson(e)).toList();
  }

  /*
  Device alias DB
  */

  /// 读取本机的自定义名称镜像：identityKey -> customName
  static Future<Map<String, String>> getDeviceAliases() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeStringMap(prefs.getString(PKEY_DEVICE_ALIAS));
  }

  /// 读取尚未同步到手机端的自定义名称：identityKey -> customName（空串表示待删除）
  static Future<Map<String, String>> getPendingAliasSync() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeStringMap(prefs.getString(PKEY_DEVICE_ALIAS_PENDING));
  }

  /// 保存自定义名称到本机镜像。
  ///
  /// [deviceKey] 是设备身份键（`Device.identityKey`），通常是硬件标识；
  /// [alias] 为空表示清除该设备的自定义名称。
  /// [synced] 为 false 时会把该设备记为待同步，等设备在线时补写。
  static Future<void> setDeviceAlias(
    String deviceKey,
    String alias, {
    bool synced = true,
  }) async {
    // 标题行等特殊条目不参与
    if (deviceKey.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final trimmed = alias.trim();

    final aliases = _decodeStringMap(prefs.getString(PKEY_DEVICE_ALIAS));
    if (trimmed.isEmpty) {
      aliases.remove(deviceKey);
    } else {
      aliases[deviceKey] = trimmed;
    }
    await prefs.setString(PKEY_DEVICE_ALIAS, json.encode(aliases));

    final pending =
        _decodeStringMap(prefs.getString(PKEY_DEVICE_ALIAS_PENDING));
    if (synced) {
      pending.remove(deviceKey);
    } else {
      pending[deviceKey] = trimmed;
    }
    await prefs.setString(PKEY_DEVICE_ALIAS_PENDING, json.encode(pending));
  }

  /// 标记某个设备的自定义名称已同步到手机端
  static Future<void> removePendingAliasSync(String deviceKey) async {
    final prefs = await SharedPreferences.getInstance();
    final pending =
        _decodeStringMap(prefs.getString(PKEY_DEVICE_ALIAS_PENDING));
    if (pending.remove(deviceKey) == null) return;
    await prefs.setString(PKEY_DEVICE_ALIAS_PENDING, json.encode(pending));
  }

  static Map<String, String> _decodeStringMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw);
      if (decoded is Map) {
        return decoded.map(
          (key, value) => MapEntry(key.toString(), value?.toString() ?? ''),
        );
      }
    } catch (e) {
      debugPrint('Db: 解析自定义名称失败 -> $e');
    }
    return {};
  }

  /*
  Configs DB
  */

  static Future<List<ScrcpyConfig>> getSavedConfig() async {
    List<ScrcpyConfig> saved = [];
    final prefs = await SharedPreferences.getInstance();

    final res = prefs.getStringList(PKEY_SAVED_CONFIG) ?? [];

    for (var r in res) {
      saved.add(ScrcpyConfig.fromJson(r));
    }

    return saved;
  }

  static Future<void> saveMainConfig(ScrcpyConfig config) async {
    final prefs = await SharedPreferences.getInstance();

    prefs.setString(PKEY_MAIN_CONFIG, config.toJson());
  }

  static Future<ScrcpyConfig> getMainConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final jsons = prefs.getString(PKEY_MAIN_CONFIG);

    if (jsons == null) {
      return defaultMirror;
    } else {
      return ScrcpyConfig.fromJson(jsons);
    }
  }

  static Future<void> saveLastUsedConfig(ScrcpyConfig config) async {
    final prefs = await SharedPreferences.getInstance();

    prefs.setString(PKEY_LASTUSED_CONFIG, config.id);
  }

  static Future<ScrcpyConfig?> getLastUsedConfig(WidgetRef ref) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final allConfig = ref.read(configsProvider);

      final res = prefs.getString(PKEY_LASTUSED_CONFIG) ?? defaultMirror.id;

      final lastUsed = allConfig.firstWhere((c) => c.id == res);

      return lastUsed;
    } on StateError catch (e) {
      debugPrint(e.toString());
      return null;
    }
  }

  static Future<void> saveConfigs(
      BuildContext context, List<ScrcpyConfig> conf) async {
    final prefs = await SharedPreferences.getInstance();
    List<String> savedJson = [];

    for (var c in conf) {
      savedJson.add(c.toJson());
    }

    prefs.setStringList(PKEY_SAVED_CONFIG, savedJson);
  }
}
