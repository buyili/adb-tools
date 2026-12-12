import 'package:adb_tools/utils/adb_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 无线调试配对对话框。
///
/// 手机的配对口令来自「开发者选项 → 无线调试 → 使用配对码配对设备」弹窗里
/// 显示的 IP:端口 + 6 位验证码，和「无线调试」主页面的连接端口不是同一个。
///
/// 配对成功后返回 [PairOutcome]，用户取消返回 null。
Future<PairOutcome?> showPairDeviceDialog(
  BuildContext context, {
  String initialIp = '',
  String initialPort = '',
}) {
  return showDialog<PairOutcome>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _PairDeviceDialog(
      initialIp: initialIp,
      initialPort: initialPort,
    ),
  );
}

class _PairDeviceDialog extends StatefulWidget {
  final String initialIp;
  final String initialPort;

  const _PairDeviceDialog({
    required this.initialIp,
    required this.initialPort,
  });

  @override
  State<_PairDeviceDialog> createState() => _PairDeviceDialogState();
}

class _PairDeviceDialogState extends State<_PairDeviceDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _ipController;
  late final TextEditingController _portController;
  final _codeController = TextEditingController();

  bool _pairing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ipController = TextEditingController(text: widget.initialIp);
    _portController = TextEditingController(text: widget.initialPort);
  }

  @override
  void dispose() {
    _ipController.dispose();
    _portController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pairing) return;
    if (!_formKey.currentState!.validate()) return;

    final ip = _ipController.text.trim();
    final port = _portController.text.trim();
    final code = _codeController.text.trim();

    setState(() {
      _pairing = true;
      _error = null;
    });

    final outcome = await ADBUtils.pair('$ip:$port', code);

    if (!mounted) return;

    if (outcome.success) {
      Navigator.of(context).pop(outcome);
      return;
    }

    setState(() {
      _pairing = false;
      _error = outcome.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('Pair Device'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'On the phone: Developer options → Wireless debugging → '
              'Pair device with pairing code. Keep that dialog open.',
              style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _ipController,
              enabled: !_pairing,
              decoration: const InputDecoration(
                labelText: 'Device IP',
                hintText: '192.168.1.116',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter the device IP.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _portController,
              enabled: !_pairing,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Pairing port',
                hintText: '41234',
                helperText: 'From the pairing dialog, not the 5555 connect port.',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                final port = int.tryParse(value?.trim() ?? '');
                if (port == null || port < 1 || port > 65535) {
                  return 'Please enter the pairing port.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _codeController,
              enabled: !_pairing,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              decoration: const InputDecoration(
                labelText: 'Pairing code',
                hintText: '123456',
                counterText: '',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                final code = value?.trim() ?? '';
                if (code.length != 6) {
                  return 'The pairing code is 6 digits.';
                }
                return null;
              },
              onFieldSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(fontSize: 12, color: colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _pairing ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _pairing ? null : _submit,
          icon: _pairing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.link),
          label: Text(_pairing ? 'Pairing...' : 'Pair'),
        ),
      ],
    );
  }
}