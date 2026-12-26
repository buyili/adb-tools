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
        // 指定过 adb 就一并交给 scrcpy（它按环境变量 ADB 找 client），
        // 避免「投屏能连、面板连不上」这种两个 client 版本不一致的怪现象。
        // 没指定时为 null，行为与历史版本一致。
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
