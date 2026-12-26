import 'package:flutter/widgets.dart';

/// MaterialApp 的根 Navigator key。
///
/// 提示（`AppToast`）等需要在没有 context 的地方弹浮层时，统一从
/// 这里取根 Navigator 的 context，避免每个页面各自存一份 key。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
