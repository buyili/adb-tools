import 'package:adb_tools/utils/app_keys.dart';
import 'package:flutter/material.dart';
import 'package:toastification/toastification.dart';

/// 提示的类型，决定图标与强调色。
enum AppToastType { success, info, warning, error }

/// 全局统一的轻量提示。
///
/// 位置固定在右上角（浮在内容之上，不压左下角菜单和右下角版本号），
/// 外观是「浅底卡片 + 1px 描边 + 左侧彩色图标」，深浅色主题各有配色。
///
/// 用法：
/// ```dart
/// AppToast.success('adb 已恢复');
/// AppToast.error('无法连接 $serial',
///     description: ip, actionLabel: '去配对', onAction: () => onPair(ip));
/// ```
///
/// - 同一条提示在 [_dedupeWindow] 内重复触发会被丢弃，避免轮询类提示刷屏。
/// - 悬停时暂停倒计时并浮出关闭按钮，移开后继续计时。
class AppToast {
  AppToast._();

  /// 同文案去重窗口：10 秒轮询、连续点击等场景下避免叠出多条。
  static const Duration _dedupeWindow = Duration(milliseconds: 1500);

  /// 最近弹出过的提示（key → 时间）。
  static final Map<String, DateTime> _recent = {};

  static void success(
    String message, {
    String? description,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    show(
      message,
      type: AppToastType.success,
      description: description,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );
  }

  static void info(
    String message, {
    String? description,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    show(
      message,
      type: AppToastType.info,
      description: description,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );
  }

  static void warning(
    String message, {
    String? description,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    show(
      message,
      type: AppToastType.warning,
      description: description,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );
  }

  static void error(
    String message, {
    String? description,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    show(
      message,
      type: AppToastType.error,
      description: description,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );
  }

  /// 立刻清掉当前所有提示。
  ///
  /// 典型用法：先弹「正在检查更新…」，结果回来前先清掉，避免两条并存。
  static void dismissAll() {
    _recent.clear();
    toastification.dismissAll(delayForAnimation: false);
  }

  static void show(
    String message, {
    AppToastType type = AppToastType.info,
    String? description,
    String? actionLabel,
    VoidCallback? onAction,
    Duration? duration,
  }) {
    final now = DateTime.now();
    _recent.removeWhere((_, at) => now.difference(at) > _dedupeWindow);
    final key = '${type.name}\u0000$message\u0000${description ?? ''}';
    if (_recent.containsKey(key)) return;
    _recent[key] = now;

    // 根 Navigator 的 context 用于拿到 Directionality 与主题；
    // 首帧之前它还没挂上，此时不弹（Overlay 也还不存在）。
    final context = appNavigatorKey.currentContext;
    if (context == null) {
      debugPrint('AppToast: root context 未就绪，跳过提示「$message」');
      return;
    }

    final hasAction = actionLabel != null && onAction != null;

    toastification.showCustom(
      context: context,
      alignment: Alignment.topRight,
      animationDuration: const Duration(milliseconds: 220),
      animationBuilder: _slideInFromRight,
      autoCloseDuration: duration ?? _defaultDuration(type, hasAction),
      builder: (ctx, item) => _AppToastCard(
        item: item,
        type: type,
        message: message,
        description: description,
        actionLabel: hasAction ? actionLabel : null,
        onAction: onAction,
      ),
    );
  }

  static Duration _defaultDuration(AppToastType type, bool hasAction) {
    if (hasAction) return const Duration(seconds: 6);
    return switch (type) {
      AppToastType.success || AppToastType.info => const Duration(seconds: 2),
      AppToastType.warning => const Duration(seconds: 3),
      AppToastType.error => const Duration(seconds: 4),
    };
  }

  /// 淡入 + 从右侧轻滑入（覆盖默认的上下滑）。
  static Widget _slideInFromRight(
    BuildContext context,
    Animation<double> animation,
    Alignment alignment,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.10, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// 单条提示卡片：浅底 + 描边 + 彩色图标，悬停浮出关闭按钮。
class _AppToastCard extends StatefulWidget {
  const _AppToastCard({
    required this.item,
    required this.type,
    required this.message,
    this.description,
    this.actionLabel,
    this.onAction,
  });

  final ToastificationItem item;
  final AppToastType type;
  final String message;
  final String? description;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  State<_AppToastCard> createState() => _AppToastCardState();
}

class _AppToastCardState extends State<_AppToastCard> {
  bool _hover = false;

  void _onEnter() {
    setState(() => _hover = true);
    widget.item.pause();
  }

  void _onExit() {
    setState(() => _hover = false);
    widget.item.start();
  }

  void _close() {
    toastification.dismiss(widget.item);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final accent = _accentColor(widget.type, scheme, dark);
    final background = dark ? scheme.surfaceContainerHighest : scheme.surface;

    return MouseRegion(
      onEnter: (_) => _onEnter(),
      onExit: (_) => _onExit(),
      // 浮层不在 Material 树里，TextButton / InkWell 会报
      // 「No Material widget found」，这里补一层透明 Material。
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          // 多条提示之间留出间隙（卡片在 overlay 的水平方向上已被撑满）
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: dark ? 0.40 : 0.10),
                blurRadius: _hover ? 16 : 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  _iconData(widget.type),
                  size: 18,
                  color: accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                    if (widget.description != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        widget.description!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (widget.actionLabel != null) ...[
                      const SizedBox(height: 2),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () {
                            _close();
                            widget.onAction?.call();
                          },
                          style: TextButton.styleFrom(
                            foregroundColor: accent,
                            minimumSize: const Size(0, 26),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: Text(widget.actionLabel!),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 20,
                height: 18,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 140),
                  opacity: _hover ? 1 : 0,
                  child: InkWell(
                    onTap: _close,
                    borderRadius: BorderRadius.circular(4),
                    child: Icon(
                      Icons.close,
                      size: 14,
                      color: scheme.outline,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _iconData(AppToastType type) {
    return switch (type) {
      AppToastType.success => Icons.check_circle_outline,
      AppToastType.info => Icons.info_outline,
      AppToastType.warning => Icons.warning_amber_rounded,
      AppToastType.error => Icons.error_outline,
    };
  }

  static Color _accentColor(
    AppToastType type,
    ColorScheme scheme,
    bool dark,
  ) {
    return switch (type) {
      AppToastType.success =>
        dark ? const Color(0xFF66BB6A) : const Color(0xFF2E7D32),
      AppToastType.info => scheme.primary,
      AppToastType.warning =>
        dark ? const Color(0xFFFFB74D) : const Color(0xFFEF8B00),
      AppToastType.error => scheme.error,
    };
  }
}
