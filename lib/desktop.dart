import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'style.dart';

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
    if (preset == WindowPreset.maximized) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => windowManager.maximize(),
      );
    }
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

  static Future<bool> enabled() async {
    if (Platform.isWindows) {
      final result = await Process.run(_reg, ['query', key, '/v', name]);
      return result.exitCode == 0;
    }
    return Platform.isLinux && await _launcher.exists();
  }

  static Future<void> set(bool value) async {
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
          '"${Platform.resolvedExecutable}"',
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
          '[Desktop Entry]\nType=Application\nName=Dayloom\nExec="$binary"\nX-GNOME-Autostart-enabled=true\n',
          flush: true,
        );
      } else if (await file.exists()) {
        await file.delete();
      }
    }
    if (await enabled() != value) throw const FileSystemException('无法确认启动项');
  }
}

class DesktopFrame extends StatelessWidget {
  final Widget child;
  const DesktopFrame(this.child, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = context;
    return VirtualWindowFrame(
      child: Material(
        color: c.colors.surface,
        child: Column(
          children: [
            Container(
              height: 42,
              decoration: BoxDecoration(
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
                              'assets/dayloom.png',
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
