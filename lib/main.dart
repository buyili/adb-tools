import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adb_tools/db/db.dart';
import 'package:adb_tools/providers/app_provider.dart';
import 'package:adb_tools/providers/theme_provider.dart';
import 'package:adb_tools/utils/setup.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:toastification/toastification.dart';
import 'package:window_manager/window_manager.dart';

import 'pages/main_page.dart';

const int port = kDebugMode ? 6665 : 6666;

ServerSocket? server;

/// 启动时传入的文件路径（命令行参数），在主实例启动后消费。
List<String> initialFiles = [];

/// 浅色 / 深色主题各自使用的窗口图标（相对 flutter_assets）
///
/// 图标文件需放在 assets/icons/ 下，并在 pubspec.yaml 的 assets: 里列出目录。
/// 默认两套使用同一文件占位，后续替换为真正的浅色 / 深色风格图标即可。
const String _lightIcon = 'icons/app_icon_light.ico';
const String _darkIcon  = 'icons/app_icon_dark.ico';

/// 将应用主题模式解析为实际亮度，用于同步原生窗口标题栏
Brightness _resolveBrightness(ThemeMode mode) {
  return switch (mode) {
    ThemeMode.light => Brightness.light,
    ThemeMode.dark => Brightness.dark,
    ThemeMode.system =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
  };
}

/// 根据主题模式返回对应的窗口图标路径
String _resolveIcon(ThemeMode mode) {
  return _resolveBrightness(mode) == Brightness.dark ? _darkIcon : _lightIcon;
}

Future<void> main(List<String> args) async {
  bool isServer = false;

  try {
    // 尝试建立Socket服务器（第一个实例）
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    isServer = true;

    // 保存主实例启动时的命令行参数，等 UI 层就绪后消费
    initialFiles = args.toList();
    debugPrint("Socket 服务已启动，初始文件: $initialFiles");
    // 监听函数在ProvideScope组件下_MainAppState中调用
  } catch (e) {
    isServer = false;
  }

  if (!isServer) {
    // 如果不是Server，说明已有实例在运行 → 把参数传过去
    if (args.isNotEmpty) {
      final filePath = args[0];
      try {
        final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
        socket.write(filePath);
        await socket.flush();
        await socket.close();
        debugPrint("已将文件路径传给主实例: $filePath");
      } catch (e) {
        debugPrint("发送文件路径失败: $e");
      }
    }
    // 退出自己
    exit(0);
  }

  // Try to resize and reposition the window to be half the width and height
  // of its screen, centered horizontally and shifted up from center.
  WidgetsFlutterBinding.ensureInitialized();
  // Must add this line.
  await windowManager.ensureInitialized();

  var themeMode = await Db.getSavedTheme();

  WindowOptions windowOptions = const WindowOptions(
    size: Size(1280, 720),
    center: true,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.normal,
  );
  windowManager.waitUntilReadyToShow(windowOptions, () async {
    // 让原生标题栏（含关闭/最小化/最大化按钮）的明暗与应用主题保持一致
    await windowManager.setBrightness(_resolveBrightness(themeMode));
    // 窗口图标也跟随主题切换
    await windowManager.setIcon(_resolveIcon(themeMode));
    await windowManager.show();
    await windowManager.focus();
  });

  runApp(ProviderScope(
    overrides: [
      themeProvider.overrideWith(
        (ref) => ThemeProvider.from(themeMode),
      )
    ],
    child: const MainApp(),
  ));
}

class MainApp extends ConsumerStatefulWidget {
  const MainApp({super.key});

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> with WidgetsBindingObserver {
  /// 持有 MaterialApp 内部的 navigator context，
  /// 用于 toastification.show（需要 Directionality 存在的 context）。
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    // 监听端口
    if (server != null) {
      server?.listen((client) {
        debugPrint(
            "收到连接: ${client.remoteAddress.address}:${client.remotePort}");
        client.transform(StreamTransformer.fromHandlers(
          handleData: (Uint8List data, EventSink<String> sink) {
            sink.add(utf8.decode(data));
          },
        )).listen((data) {
          debugPrint("收到文件路径: $data");
          // 先把窗口拉到前台（用户通过右键菜单触发时，窗口可能在后台）
          _bringToFront();
          _addFile(data);
        });
      });
    }

    // 消费启动时的命令行参数（主实例首次启动时由 Shell 传入的文件）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final path in initialFiles) {
        debugPrint("启动参数: $path");
        _addFile(path);
      }
      initialFiles.clear();
    });

    // Initialize the setup
    SteupUtils.init();
  }

  /// 将窗口唤醒到前台（显示 + 聚焦）。
  Future<void> _bringToFront() async {
    try {
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.show();
      await windowManager.focus();
    } catch (e) {
      debugPrint("bringToFront 失败: $e");
    }
  }

  /// 将文件添加到待安装列表，并通过 toast 提示结果。
  void _addFile(String path) {
    final xfile = XFile(path);
    final files = ref.read(filesProvider);
    final index = files.indexWhere((file) => file.path == path);
    final navContext = _navKey.currentContext;
    if (navContext == null) {
      debugPrint('navContext 还未就绪，跳过 toast');
    }
    if (index != -1) {
      if (navContext != null) {
        toastification.show(
          context: navContext,
          title: Text('已存在：${xfile.name}'),
          description: const Text('该文件已在待安装列表中'),
          style: ToastificationStyle.minimal,
          type: ToastificationType.warning,
          autoCloseDuration: const Duration(seconds: 2),
        );
      }
      return;
    }
    ref.read(filesProvider.notifier).state = [...files, xfile];
    if (navContext != null) {
      toastification.show(
        context: navContext,
        title: Text('已添加：${xfile.name}'),
        style: ToastificationStyle.minimal,
        type: ToastificationType.success,
        autoCloseDuration: const Duration(seconds: 2),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    // 跟随系统主题时，系统明暗变化后同步标题栏与窗口图标
    if (ref.read(themeProvider) == ThemeMode.system) {
      windowManager.setBrightness(_resolveBrightness(ThemeMode.system));
      windowManager.setIcon(_resolveIcon(ThemeMode.system));
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeProvider);

    ref.listen<ThemeMode>(themeProvider, (previous, next) {
      windowManager.setBrightness(_resolveBrightness(next));
      windowManager.setIcon(_resolveIcon(next));
    });

    return MaterialApp(
      navigatorKey: _navKey,
      debugShowCheckedModeBanner: true,
      themeMode: themeMode,
      theme: ThemeData(
        colorSchemeSeed: Colors.green,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.green,
        brightness: Brightness.dark,
      ),
      // ToastificationWrapper 放在 builder 里，确保 context 能找到
      // Directionality（MaterialApp 提供），否则 toastification.show
      // 会因为 Directionality.of 返回 null 而崩溃。
      builder: (context, child) => ToastificationWrapper(child: child!),
      home: const MainPage(),
    );
  }
}
