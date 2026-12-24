import 'dart:io';

import 'package:dayloom/appearance.dart';
import 'package:dayloom/planner.dart';
import 'package:dayloom/style.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('icon palette and backdrop preferences survive restart', () async {
    final dir = await Directory.systemTemp.createTemp('dayloom-appearance-');
    addTearDown(() => dir.delete(recursive: true));
    final p = Planner(directory: dir);
    await p.load();
    expect(WindowEffect.restore(null), WindowEffect.solid);
    expect(WindowEffect.restore('unknown'), WindowEffect.solid);
    p.preferences(accent: 2);
    expect(iconAsset(p), 'assets/icons/2.png');
    p.preferences(icon: 4, effect: WindowEffect.acrylic);
    p.setOpacity(68);
    p.preferences(effect: WindowEffect.transparent);
    p.setOpacity(96);
    p.preferences(effect: WindowEffect.acrylic);
    p.preferences(accent: 7);
    p.dispose();

    final restored = Planner(directory: dir);
    await restored.load();
    expect(restored.effect, WindowEffect.acrylic);
    expect(restored.opacityPercent(false), 68);
    restored.preferences(effect: WindowEffect.transparent);
    expect(restored.opacityPercent(true), 96);
    expect(iconAsset(restored, windows: true), 'assets/icons/4.ico');
    restored.preferences(icon: -1);
    expect(iconAsset(restored), 'assets/icons/7.png');
    restored.dispose();
  });

  testWidgets(
    'desktop material and icon controls fit a narrow panel',
    (t) async {
      const appearance = MethodChannel('dayloom/appearance');
      const acrylic = MethodChannel('com.alexmercerind/flutter_acrylic');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(appearance, (call) async {
        calls.add(call.method);
        return call.method == 'supportsTransparency' ? true : null;
      });
      messenger.setMockMethodCallHandler(acrylic, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(appearance, null);
        messenger.setMockMethodCallHandler(acrylic, null);
      });
      final planner = Planner();
      addTearDown(planner.dispose);
      await t.pumpWidget(
        MaterialApp(
          theme: theme(Brightness.light),
          home: ListenableBuilder(
            listenable: planner,
            builder: (_, _) => AppearanceFrame(
              planner,
              child: Scaffold(
                body: SizedBox(width: 240, child: AppearanceSettings(planner)),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('跟随主题色'));
      await t.pumpAndSettle();
      await t.tap(find.text('海蓝'));
      await t.pumpAndSettle();
      expect(planner.iconIndex, 1);
      await t.tap(find.text('纯色'));
      await t.pumpAndSettle();
      await t.tap(find.text('云母'));
      await t.pumpAndSettle();
      expect(planner.effect, WindowEffect.mica);
      if (Platform.isWindows) {
        expect(
          calls,
          containsAllInOrder(['Initialize', 'resetBackdrop', 'SetEffect']),
        );
      } else {
        expect(calls, contains('supportsTransparency'));
      }
      double opacity() =>
          t.element(find.byType(AppearanceSettings)).panelColor.a;
      expect(opacity(), lessThan(1.0));
      final before = opacity();
      await t.tap(find.byType(Slider));
      await t.pumpAndSettle();
      expect(opacity(), greaterThan(before));
      expect(planner.opacityPercent(false), closeTo(60, 2));
      planner.preferences(effect: WindowEffect.solid);
      await t.pumpAndSettle();
      expect(opacity(), 1.0);
    },
    skip: !(Platform.isWindows || Platform.isLinux),
  );
}
