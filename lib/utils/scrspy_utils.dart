import 'dart:convert';

import 'package:adb_tools/models/scrcpy_related/scrcpy_config.dart';
import 'package:adb_tools/models/cmd_task.dart';
import 'package:adb_tools/providers/app_provider.dart';
import 'package:process_run/process_run.dart';

import '../providers/output_text_model.dart';
import 'adb_env.dart';

class ScrcpyUtils {
  static const String cmd = "scrcpy";

  static Future<void> run(String script) async {
    // get OutputTextModel instance.
    OutputTextNotifier notifier = OutputTextModelFactory.getIns();

    int taskIndex = notifier.addTask(script);

    var controller = ShellLinesController();
    var shell = Shell(
        workingDirectory: workDir,
        // 投屏始终用本应用解析到的那个 adb：scrcpy 只认环境变量 ADB，不传的话
        // 它自己按工作目录/PATH 另找一个，就会出现「面板/命令用 client A、
        // 投屏用 client B」，版本不一致时 server 互相踢。解析不到时才为 null，
        // 退回 scrcpy 自己的默认行为。
        environment: AdbEnv.scrcpyEnv,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
        stdout: controller.sink,
        verbose: false);
    controller.stream.listen((event) {
      // Handle output
      notifier.addTaskOutputLine(taskIndex, event);

      // ...
      // If needed kill the shell
      // shell.kill();
    });
    try {
      await shell.run(script);

      notifier.updateTaskStatus(taskIndex, CmdTaskStatus.success);
    } catch (_) {
      // We might get a shell exception
      notifier.updateTaskStatus(taskIndex, CmdTaskStatus.failure);
    }
    shell.kill();
    controller.close();
  }

  static Future<void> start(String serial, ScrcpyConfig config) async {
    final turnScreenOff = config.deviceOptions.turnOffDisplay;
    final showTouches = config.deviceOptions.showTouches;
    final stayAwake = config.deviceOptions.stayAwake;
    final videoBitrate = config.videoOptions.videoBitrate;
    await run([
      cmd,
      '-s',
      serial,
      turnScreenOff ? '-S' : '',
      showTouches ? '--show-touches' : '',
      stayAwake ? '--stay-awake' : '',
      '-b',
      '${videoBitrate}M',
    ].join(' '));
  }
}
