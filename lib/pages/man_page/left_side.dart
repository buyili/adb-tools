import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/models/device.dart';
import 'package:adb_tools/pages/man_page/left_side/apk_drop_target.dart';
import 'package:adb_tools/pages/man_page/left_side/device_list.dart';
import 'package:adb_tools/pages/man_page/left_side/top_form.dart';
import 'package:adb_tools/providers/device_list_provider.dart';
import 'package:adb_tools/utils/adb_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class LeftSide extends ConsumerStatefulWidget {
  const LeftSide({super.key});

  @override
  ConsumerState<LeftSide> createState() => _LeftSideState();
}

class _LeftSideState extends ConsumerState<LeftSide> {
  Future<void> showConnectedDevices() async {
    refreshDeviceList(ref);
  }

  // connect to device and save ip address and port to isar
  void onConnectInputIPAddress(String ip, String port) async {
    // connect to device
    bool connected = await ADBUtils.connect('$ip:$port');
    showConnectedDevices();
    if (!connected) {
      debugPrint("connection failed");
      return;
    }

    onSaveDeviceIPAddressToDB(ip, port, showExistsSnackBar: false);
  }

  // save ip address and port to isar
  void onSaveDeviceIPAddressToDB(String ip, String port,
      {bool showExistsSnackBar = true}) async {
    var serialNumber = '$ip:$port';
    var notifier = ref.read(deviceListNotifierProvider);
    var history = notifier.historyDevices;

    // 设备刚连上时能读到硬件标识，用它判断是不是同一台设备（换了地址也算同一台）
    var hardwareId = '';
    var connectedIdx = notifier.connectedDevices
        .indexWhere((device) => device.serialNumber == serialNumber);
    if (connectedIdx != -1) {
      hardwareId = notifier.connectedDevices[connectedIdx].hardwareId ?? '';
    }

    var existsIdx = history.indexWhere((device) =>
        device.serialNumber == serialNumber ||
        (hardwareId.isNotEmpty && device.hardwareId == hardwareId));

    if (existsIdx != -1) {
      var existing = history[existsIdx];
      if (existing.serialNumber == serialNumber) {
        // 地址也一样，说明记录已存在
        if (showExistsSnackBar) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('$serialNumber already exists.')),
          );
        }
        return;
      }

      // 同一台设备换了地址：只刷新地址，不新增记录
      existing
        ..serialNumber = serialNumber
        ..hardwareId = hardwareId.isNotEmpty ? hardwareId : existing.hardwareId
        ..lastSeenAt = DateTime.now().millisecondsSinceEpoch;
      notifier.setHistoryDevices(history);
      Db.saveAdbDevice(history);
      return;
    }

    var newDevice = Device()
      ..serialNumber = serialNumber
      ..hardwareId = hardwareId.isNotEmpty ? hardwareId : null
      ..lastSeenAt = DateTime.now().millisecondsSinceEpoch;
    notifier.addHistoryDevice(newDevice);
    Db.saveAdbDevice(notifier.historyDevices);
  }

  // open port for use adb over Wi-Fi
  void onOpenTcpipPort(DeviceInfo device) async {
    await ADBUtils.openTcpipPort(device.serialNumber);
  }

  // get device ip and connect
  void onGetIpAndConnect(DeviceInfo device) async {
    // check tcpip opened
    var tcpipPort = await ADBUtils.getTcpipPort(device.serialNumber);
    if (tcpipPort.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please open tcpip port first.')),
        );
      }
      return;
    }

    // get device ip
    var ip = await ADBUtils.getDeviceIp(device.serialNumber);
    if (ip.isEmpty) {
      // show snackbar if ip is empty
      var snackBar = SnackBar(
        content: Text('Not found device ip for [${device.serialNumber}].'),
        action: SnackBarAction(
          label: 'Close',
          onPressed: () {
            // Some code to undo the change.
            ScaffoldMessenger.of(context).clearSnackBars();
          },
        ),
      );

      // Find the ScaffoldMessenger in the widget tree
      // and use it to show a SnackBar.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(snackBar);
      }
      return;
    }

    await ADBUtils.connect(ip);
    onSaveDeviceIPAddressToDB(ip, tcpipPort, showExistsSnackBar: false);
    await showConnectedDevices();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // text input
        TopForm(
          onSubmit: onConnectInputIPAddress,
          onSave: onSaveDeviceIPAddressToDB,
        ),

        const SizedBox(height: 10.0),
        const Divider(
          height: 1,
        ),

        // device list
        Expanded(
          flex: 6,
          child: DeviceList(
            onGetIpAndConnect: onGetIpAndConnect,
          ),
        ),

        const SizedBox(height: 10.0),

        const Expanded(
          flex: 4,
          child: ApkDragTarget(),
        ),
      ],
    );
  }
}
