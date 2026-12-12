import 'package:flutter/material.dart';

/// 分区标题的行高。标题文字和右侧状态徽标都按这个高度摆，
/// 两边盒子等高之后才会真正在视觉上居中（字号不同时靠 center 对齐会偏）。
const double kSectionTitleHeight = 24;

class DivideTitle extends StatelessWidget {
  const DivideTitle({
    super.key,
    required this.title,
    this.trailing,
  });

  final String title;

  /// 标题右侧的小部件，例如分区状态徽标
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 18, fontWeight: FontWeight.bold);

    return Padding(
      padding: const EdgeInsets.only(top: 18, right: 8, bottom: 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
              // 把行盒高度钉死成 kSectionTitleHeight：默认行高是按字体度量算的，
              // 和右侧徽标的盒子对不齐，会看起来往下坠几像素
              strutStyle: StrutStyle.fromTextStyle(
                style,
                height: kSectionTitleHeight / style.fontSize!,
                forceStrutHeight: true,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}
