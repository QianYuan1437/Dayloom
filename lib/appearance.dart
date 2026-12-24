import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart' as acrylic;

import 'planner.dart';
import 'style.dart';

enum WindowEffect {
  solid('纯色'),
  mica('云母'),
  acrylic('亚克力'),
  transparent('透明');

  const WindowEffect(this.label);
  final String label;

  static WindowEffect restore(Object? name) =>
      values.where((v) => v.name == name).firstOrNull ?? solid;
}

String iconAsset(Planner p, {bool windows = false}) {
  final index = p.iconIndex == -1 ? p.accentIndex : p.iconIndex;
  return 'assets/icons/$index.${windows ? 'ico' : 'png'}';
}

const _appearance = MethodChannel('dayloom/appearance');
Future<void>? _initialized;

/// All native effects target one window. Serialize updates so a slower
/// initialization cannot restore a previous selection or dark mode.
class AppearanceFrame extends StatefulWidget {
  const AppearanceFrame(this.planner, {super.key, required this.child});
  final Planner planner;
  final Widget child;

  @override
  State<AppearanceFrame> createState() => _AppearanceFrameState();
}

class _AppearanceFrameState extends State<AppearanceFrame> {
  (WindowEffect, bool)? _requested;
  WindowEffect _applied = WindowEffect.solid;
  Future<void> _pending = Future.value();
  String? _icon;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(AppearanceFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  Future<void> _setLinuxIcon(String path) async {
    try {
      final folder = File(Platform.resolvedExecutable).parent.path;
      await _appearance.invokeMethod<void>(
        'setIcon',
        '$folder/data/flutter_assets/$path',
      );
    } on Exception {
      // Keep the packaged icon when the shell cannot change a window icon.
    }
  }

  void _update() {
    if (Platform.isLinux) {
      final path = iconAsset(widget.planner);
      if (_icon != path) {
        _icon = path;
        unawaited(_setLinuxIcon(path));
      }
    }
    final effect = MediaQuery.highContrastOf(context)
        ? WindowEffect.solid
        : widget.planner.effect;
    final dark = context.dark;
    final key = (effect, dark);
    if (_requested == key) return;
    _requested = key;
    _pending = _pending.then((_) async {
      if (!mounted || _requested != key) return;
      var result = effect;
      try {
        if (Platform.isLinux && effect != WindowEffect.solid) {
          final supports = await _appearance.invokeMethod<bool>(
            'supportsTransparency',
          );
          result = supports == true
              ? WindowEffect.transparent
              : WindowEffect.solid;
        } else if (Platform.isWindows &&
            (effect != WindowEffect.solid || _initialized != null)) {
          _initialized ??= acrylic.Window.initialize();
          await _initialized;
          await _appearance.invokeMethod<void>('resetBackdrop');
          await acrylic.Window.setEffect(
            effect: acrylic.WindowEffect.values.byName(effect.name),
            dark: dark,
            color: effect == WindowEffect.transparent
                ? Colors.transparent
                : (dark ? const Color(0xff101416) : const Color(0xfffafbfc))
                      .withValues(alpha: effect == WindowEffect.solid ? 1 : .3),
          );
        }
      } on Exception {
        result = WindowEffect.solid;
      }
      final failed =
          effect != WindowEffect.solid && result == WindowEffect.solid;
      if (!mounted ||
          _requested != key ||
          (_applied == result && _failed == failed)) {
        return;
      }
      setState(() {
        _applied = result;
        _failed = failed;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final alpha = switch (_applied) {
      WindowEffect.solid => 1.0,
      WindowEffect.mica => .26,
      WindowEffect.acrylic => .44,
      WindowEffect.transparent => context.dark ? .80 : .74,
    };
    return _MaterialStatus(
      failed: _failed,
      child: Theme(
        data: theme.copyWith(
          scaffoldBackgroundColor: theme.scaffoldBackgroundColor.withValues(
            alpha: alpha,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

class _MaterialStatus extends InheritedWidget {
  const _MaterialStatus({required this.failed, required super.child});
  final bool failed;

  @override
  bool updateShouldNotify(_MaterialStatus oldWidget) =>
      failed != oldWidget.failed;
}

class AppearanceSettings extends StatelessWidget {
  const AppearanceSettings(this.p, {super.key});
  final Planner p;

  @override
  Widget build(BuildContext context) {
    final desktop = Platform.isWindows || Platform.isLinux;
    String? hint;
    if (desktop && p.effect != WindowEffect.solid) {
      if (MediaQuery.highContrastOf(context)) {
        hint = '高对比度模式下使用纯色背景。';
      } else if (context
              .dependOnInheritedWidgetOfExactType<_MaterialStatus>()
              ?.failed ==
          true) {
        hint = '当前桌面无法启用所选材质，已使用纯色。';
      } else if (Platform.isLinux && p.effect != WindowEffect.transparent) {
        hint = '此材质在 Ubuntu 上显示为透明背景。模糊效果由桌面合成器提供。';
      }
    }
    Widget option(String name, Widget field, {Widget? icon}) => LayoutBuilder(
      builder: (c, box) {
        final label = Row(
          children: [
            if (icon != null) ...[icon, gap(9)],
            Flexible(child: Text(name, style: type(15))),
          ],
        );
        final width = MediaQuery.sizeOf(c).width < 600 ? 164.0 : 218.0;
        if (box.maxWidth < width + 126 ||
            MediaQuery.textScalerOf(c).scale(14) > 18) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [label, gap(7), field],
          );
        }
        return Row(
          children: [
            Expanded(child: label),
            gap(12),
            SizedBox(width: width, child: field),
          ],
        );
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gap(16),
        Divider(height: 1, color: context.line),
        gap(14),
        option(
          desktop ? '图标颜色' : '应用内图标颜色',
          RoundedChoice<int>(
            label: '图标颜色',
            value: p.iconIndex,
            options: {
              -1: '跟随主题色',
              for (var i = 0; i < palettes.length; i++) i: palettes[i].$1,
            },
            onSelected: (index) => p.preferences(icon: index),
          ),
          icon: Image.asset(iconAsset(p), width: 25, height: 25),
        ),
        if (desktop) ...[
          gap(10),
          option(
            '窗口材质',
            RoundedChoice<WindowEffect>(
              label: '窗口材质',
              value: p.effect,
              options: {for (final e in WindowEffect.values) e: e.label},
              onSelected: (effect) => p.preferences(effect: effect),
            ),
          ),
          if (hint != null) ...[
            gap(8),
            Text(hint, style: type(13, color: context.muted)),
          ],
        ],
      ],
    );
  }
}
