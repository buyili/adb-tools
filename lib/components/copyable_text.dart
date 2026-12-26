import 'package:adb_tools/components/app_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CopyableText extends StatelessWidget {
  final String text;

  const CopyableText(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () async {
        // 将文本复制到剪切板
        await Clipboard.setData(ClipboardData(text: text));
        AppToast.success('已复制');
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Text(
          text,
        ),
      ),
    );
  }
}
