import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'style.dart';
import 'appearance.dart';
import 'planner.dart';

enum WindowPreset {
  compact('紧凑', Size(900, 640)),
  standard('标准', Size(1160, 780)),
  spacious('宽敞', Size(1380, 900)),
  maximized('最大化', Size(1160, 780));

  const WindowPreset(this.label, this.size);
  final String label;
  final Size size;

  Size fit(Size area) => Size(
    math.min(size.width, area.width * .94),
    math.min(size.height, area.height * .94),
  );
  String get description => this == maximized
      ? label
      : '$label  ${size.width.toInt()} × ${size.height.toInt()}';
}

class Desktop {
  static bool get supported => Platform.isWindows || Platform.isLinux;
  static bool ready = false;
  static Future<void> initialize(WindowPreset preset) async {
    if (!supported) return;
    await windowManager.ensureInitialized();
    var area = const Size(1160, 780);
    try {
      final display = await screenRetriever.getPrimaryDisplay();
      area = display.visibleSize ?? display.size;
    } on Exception {
      // Desktop compositors can withhold the work area.
    }
    final size = preset.fit(area);
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        title: 'Dayloom',
        center: true,
        size: size,
        minimumSize: Size(
          math.min(360, size.width),
          math.min(480, size.height),
        ),
        titleBarStyle: TitleBarStyle.hidden,
      ),
    );
    ready = true;
  }

  static Future<void> showErrorWindow() async {
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(false);
    await windowManager.show();
  }
}

class Startup {
  static const key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const name = 'Dayloom';
  static String get _reg =>
      '${Platform.environment['SystemRoot']}/System32/reg.exe';
  static File get _launcher {
    final home =
        Platform.environment['XDG_CONFIG_HOME'] ??
        '${Platform.environment['HOME']}/.config';
    return File('$home/autostart/io.github.qianyuan1437.dayloom.desktop');
  }

  static Future<({bool enabled, bool silent})> status() async {
    String command = '';
    if (Platform.isWindows) {
      final result = await Process.run(_reg, ['query', key, '/v', name]);
      if (result.exitCode == 0) command = result.stdout.toString().trim();
    } else if (Platform.isLinux && await _launcher.exists()) {
      final lines = await _launcher.readAsLines();
      if (!lines.contains('Hidden=true') &&
          !lines.contains('X-GNOME-Autostart-enabled=false')) {
        command =
            lines.where((line) => line.startsWith('Exec=')).firstOrNull ?? '';
      }
    }
    return (
      enabled: command.isNotEmpty,
      silent: command.trimRight().endsWith(' --silent'),
    );
  }

  static Future<void> set(bool value, {required bool silent}) async {
    final args = silent ? ' --silent' : '';
    if (!Desktop.supported) throw UnsupportedError('desktop only');
    if (Platform.isWindows) {
      final result = await Process.run(_reg, [
        value ? 'add' : 'delete',
        key,
        '/v',
        name,
        if (value) ...[
          '/t',
          'REG_SZ',
          '/d',
          '"${Platform.resolvedExecutable}"$args',
        ],
        '/f',
      ]);
      if (result.exitCode != 0) throw const FileSystemException('启动项写入失败');
    } else {
      final file = _launcher;
      if (value) {
        await file.parent.create(recursive: true);
        final binary = Platform.resolvedExecutable
            .replaceAll('%', '%%')
            .replaceAll(r'\', r'\\\\')
            .replaceAll('"', r'\\"')
            .replaceAll(r'$', r'\\$')
            .replaceAll('`', r'\\`');
        await file.writeAsString(
          '[Desktop Entry]\nType=Application\nName=Dayloom\nExec="$binary"$args\nX-GNOME-Autostart-enabled=true\n',
          flush: true,
        );
      } else if (await file.exists()) {
        await file.delete();
      }
    }
    final actual = await status();
    if (actual.enabled != value || (value && actual.silent != silent)) {
      throw const FileSystemException('无法确认启动项');
    }
  }
}

class DesktopFrame extends StatelessWidget {
  final Widget child;
  final Planner planner;
  final VoidCallback? hide;
  const DesktopFrame(this.planner, this.child, {super.key, this.hide});
  @override
  Widget build(BuildContext context) {
    final c = context;
    return VirtualWindowFrame(
      child: Material(
        color: Colors.transparent,
        child: Column(
          children: [
            Container(
              height: 42,
              decoration: BoxDecoration(
                color: c.panelColor,
                border: Border(bottom: BorderSide(color: c.line)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: DragToMoveArea(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: Row(
                          children: [
                            Image.asset(
                              iconAsset(planner),
                              width: 23,
                              height: 23,
                            ),
                            gap(9),
                            Flexible(
                              child: Text(
                                'Dayloom',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(15, weight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '收起到托盘',
                    iconSize: 19,
                    onPressed: hide,
                    icon: const Icon(Icons.expand_more_rounded),
                  ),
                  SizedBox(
                    width: 162,
                    child: WindowCaption(
                      brightness: c.colors.brightness,
                      backgroundColor: Colors.transparent,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}
