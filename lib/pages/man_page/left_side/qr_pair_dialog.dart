import 'dart:async';

import 'package:adb_tools/utils/adb_utils.dart';
import 'package:adb_tools/utils/qr_pairing.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// 扫码配对对话框的结果。
sealed class QrPairResult {
  const QrPairResult();
}

/// 已经配好了，[outcome] 里带着配对端口和手机序列号
class QrPairPaired extends QrPairResult {
  final PairOutcome outcome;

  const QrPairPaired(this.outcome);
}

/// 用户要改用 6 位配对码，调用方接着弹配对码对话框
class QrPairSwitchToCode extends QrPairResult {
  const QrPairSwitchToCode();
}

/// 无线调试的二维码配对（Android 11+）。
///
/// 手机扫到屏幕上的二维码后，会以二维码里的服务名广播 `_adb-tls-pairing._tcp`，
/// 这边轮询 mDNS 认领到同名服务就自动 `adb pair`，用户全程不用抄 IP 和验证码。
Future<QrPairResult?> showQrPairDialog(BuildContext context) {
  return showDialog<QrPairResult>(
    context: context,
    barrierDismissible: false,
    builder: (context) => const _QrPairDialog(),
  );
}

class _QrPairDialog extends StatefulWidget {
  const _QrPairDialog();

  @override
  State<_QrPairDialog> createState() => _QrPairDialogState();
}

class _QrPairDialogState extends State<_QrPairDialog> {
  late QrPairTicket _ticket;

  /// 秒级重建，只为了让倒计时自己往下走
  Timer? _ticker;

  /// 每 2 秒扫一次 mDNS，等手机把配对服务广播出来
  Timer? _poller;

  String _status = '等待手机扫码…';
  bool _busy = false;
  bool _done = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _startNewTicket();
  }

  @override
  void dispose() {
    _stopTimers();
    super.dispose();
  }

  void _stopTimers() {
    _ticker?.cancel();
    _ticker = null;
    _poller?.cancel();
    _poller = null;
  }

  void _startNewTicket() {
    _stopTimers();
    _ticket = QrPairTicket.generate();
    _busy = false;
    _done = false;
    _failed = false;
    _status = '等待手机扫码…';

    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_ticket.expired && !_done) {
        _stopTimers();
        setState(() {
          _failed = true;
          _status = '二维码已过期，点「重新生成」换一张再扫';
        });
        return;
      }
      setState(() {});
    });

    _poller = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    // 手机可能已经扫完了，别等第一个 2 秒
    _poll();
  }

  Future<void> _poll() async {
    if (_busy || _done || _ticket.expired) return;
    _busy = true;
    try {
      final scan = await ADBUtils.mdnsServices();
      if (!mounted || _done) return;

      final pairing = findPairingService(scan.services, _ticket);
      if (pairing == null) {
        // 手机还没扫，或者还没把服务广播出来
        setState(() {
          if (!_failed) _status = '等待手机扫码…';
        });
        return;
      }

      setState(() {
        _status = '已发现配对服务 ${pairing.address}，正在配对…';
      });

      final outcome = await ADBUtils.pair(
        pairing.address,
        _ticket.password,
        fromQr: true,
        timeout: const Duration(seconds: 30),
      );
      if (!mounted) return;

      if (outcome.success) {
        _done = true;
        _stopTimers();
        Navigator.of(context).pop(QrPairPaired(outcome));
        return;
      }

      _stopTimers();
      setState(() {
        _failed = true;
        _status = outcome.message;
      });
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final remaining = _ticket.remaining.inSeconds.clamp(0, 600);
    final expired = _ticket.expired;

    return AlertDialog(
      title: const Text('扫码配对'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              '手机：开发者选项 → 无线调试 → 使用二维码配对设备，'
              '对着下面的二维码扫一下（Android 11 及以上）。',
              style:
                  TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Opacity(
              opacity: expired ? 0.15 : 1,
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(10),
                child: QrImageView(
                  data: _ticket.payload,
                  version: QrVersions.auto,
                  size: 200,
                  backgroundColor: Colors.white,
                  // 二维码里的服务名要一眼可核对，出错了方便比对
                  semanticsLabel: _ticket.payload,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              expired ? '二维码已失效' : '$remaining 秒后失效',
              style: TextStyle(
                fontSize: 12,
                color: expired ? colorScheme.error : colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  _done
                      ? Icons.check_circle
                      : (_failed
                          ? Icons.error_outline
                          : Icons.radar_rounded),
                  size: 14,
                  color: _failed ? colorScheme.error : colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    _status,
                    style: TextStyle(
                      fontSize: 12,
                      color: _failed ? colorScheme.error : colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(const QrPairSwitchToCode()),
          child: const Text('改用配对码'),
        ),
        FilledButton.icon(
          onPressed: _startNewTicket,
          icon: const Icon(Icons.refresh),
          label: const Text('重新生成'),
        ),
      ],
    );
  }
}
