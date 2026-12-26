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

/// 当前用来执行 adb 命令的可执行文件绝对路径。
/// 不存在或为空表示「自动」，即按系统 PATH 解析裸名 `adb`。
const PKEY_ADB_PATH = 'adb-selected-path';

/// 手动添加过的 adb 路径（StringList），参与环境检测，重启后仍会列出
const PKEY_ADB_EXTRA_PATHS = 'adb-extra-paths';
