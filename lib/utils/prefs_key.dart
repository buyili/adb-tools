// ignore_for_file: constant_identifier_names

const PKEY_APP_SETTINGS = 'app-settings';

const PKEY_APPTHEME = 'app-theme';

const PKEY_SAVED_CONFIG = 'saved-config';

const PKEY_WIRELESS_DEVICE_HX = 'wireless-history';

const PKEY_SAVED_DEVICES = 'saved-devices';

const PKEY_AUTO_CONNECT_DEVICES = 'autoconnect-devices';

const PKEY_LASTUSED_CONFIG = 'last-used-config';

const PKEY_MAIN_CONFIG = 'main-config';

const PKEY_NOTI = 'noti-settings';

const PKEY_SCRCPYVERSION = 'scrcpy-version';

const PKEY_APP_CONFIG_PAIR = 'app-config-pair';

/// 设备自定义名称的本机镜像：JSON Map<serialNumber, customName>
const PKEY_DEVICE_ALIAS = 'device-alias';

/// 尚未写入到手机端的自定义名称：JSON Map<serialNumber, customName>，
/// value 为空字符串表示需要在设备上删除该名称
const PKEY_DEVICE_ALIAS_PENDING = 'device-alias-pending';
