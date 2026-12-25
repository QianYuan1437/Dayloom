import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'appearance.dart';
import 'planner.dart';
import 'desktop.dart';

class DesktopSession with WindowListener, TrayListener {
  DesktopSession(this.p);
  final Planner p;
  bool _registered = false, _quitting = false;
  bool _maximize = false;
  String? _icon;
  (bool, String?, bool)? _menuState;
  Future<void> _pending = Future.value();

  // A successful AppIndicator registration alone doesn't guarantee that the
  // current GNOME session has a shell extension to display it.
  Future<bool> _hasTray() async {
    if (!_registered || !Platform.isLinux) return _registered;
    try {
      final result = await Process.run('/usr/bin/gdbus', [
        'call',
        '--session',
        '--dest',
        'org.freedesktop.DBus',
        '--object-path',
        '/org/freedesktop/DBus',
        '--method',
        'org.freedesktop.DBus.NameHasOwner',
        'org.kde.StatusNotifierWatcher',
      ]).timeout(const Duration(seconds: 2));
      return result.exitCode == 0 && result.stdout.toString().contains('true');
    } catch (_) {
      return false;
    }
  }

  Future<void> start(bool silent) async {
    _maximize = p.preset == WindowPreset.maximized;
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    trayManager.addListener(this);
    p.addListener(_update);
    p.releases.addListener(_update);
    _update();
    await _pending;
    p.inBackground = silent;
    if (silent && await _hasTray()) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (silent) {
        await windowManager.show();
        await windowManager.minimize();
      } else {
        await show();
      }
    });
  }

  void _update() {
    if (_quitting) return;
    _pending = _pending
        .then((_) async {
          if (_quitting) return;
          final icon = iconAsset(p, windows: Platform.isWindows);
          if (_icon != icon) {
            if (Platform.isWindows) await windowManager.setIcon(icon);
            await trayManager.setIcon(icon);
            if (Platform.isWindows) {
              await trayManager.setToolTip('Dayloom · 日织');
            }
            _icon = icon;
          }
          final state = (
            p.config != null,
            p.releases.available,
            p.board.enabled,
          );
          if (_menuState == state) return;
          await trayManager.setContextMenu(
            Menu(
              items: [
                MenuItem(key: 'show', label: '显示 Dayloom'),
                if (p.board.windows)
                  MenuItem(
                    key: 'board',
                    label: state.$3 ? '取消固定桌面待办' : '固定待办到桌面',
                  ),
                if (state.$1) MenuItem(key: 'sync', label: '立即同步'),
                if (state.$2 != null)
                  MenuItem(key: 'update', label: '查看新版本 ${state.$2}'),
                MenuItem.separator(),
                MenuItem(key: 'quit', label: '退出 Dayloom'),
              ],
            ),
          );
          _menuState = state;
          _registered = true;
        })
        .catchError((Object _) {
          // A failed icon or menu update must never strand a hidden window.
          _registered = false;
          _icon = null;
          _menuState = null;
          if (p.inBackground && !_quitting) unawaited(show());
        });
  }

  Future<void> show() async {
    if (_quitting) return;
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    if (_maximize) {
      _maximize = false;
      await windowManager.maximize();
    }
    await windowManager.focus();
    p.inBackground = false;
  }

  Future<void> quit() async {
    if (_quitting) return;
    if (p.storageError != null) {
      p.retrySave();
      if (p.storageError != null) return show();
    }
    _quitting = true;
    p.removeListener(_update);
    p.releases.removeListener(_update);
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    try {
      await _pending;
      await trayManager.destroy().timeout(const Duration(seconds: 2));
    } finally {
      // Let WM_CLOSE / GTK delete-event tear down the native host while
      // the engine and its plugin callbacks are still alive.
      await windowManager.setPreventClose(false);
      await windowManager.close();
    }
  }

  @override
  void onWindowClose() async {
    if (_quitting) return;
    if (!p.closeToTray) {
      await quit();
      return;
    }
    await hide();
  }

  Future<void> hide() async {
    if (_quitting) return;
    if (await _hasTray()) {
      await windowManager.hide();
    } else {
      await windowManager.minimize();
    }
    p.inBackground = true;
  }

  @override
  void onWindowMinimize() => p.inBackground = true;
  @override
  void onWindowRestore() => p.inBackground = false;
  @override
  void onWindowFocus() => p.inBackground = false;
  @override
  void onTrayIconMouseDown() => unawaited(show());
  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());
  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    if (_quitting) return;
    switch (menuItem.key) {
      case 'show':
        unawaited(show());
      case 'board':
        p.board.configure(pin: !p.board.enabled);
      case 'sync':
        unawaited(p.sync());
      case 'update':
        unawaited(p.releases.open());
      case 'quit':
        unawaited(quit());
    }
  }
}
