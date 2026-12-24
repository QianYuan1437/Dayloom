import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'package:dayloom/desktop.dart';
import 'package:window_manager/window_manager.dart';
import 'package:dayloom/entry.dart';
import 'package:dayloom/planner.dart';
import 'package:dayloom/storage.dart';
import 'package:dayloom/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('settings help appears only on hover, clear of bottom edge', (
    t,
  ) async {
    final p = Planner();
    await t.pumpWidget(Dayloom(p));
    await t.pumpAndSettle();
    await t.tap(find.text('设置'));
    await t.pumpAndSettle();
    final title = find.text('开机自启');
    await t.ensureVisible(title);
    await t.pumpAndSettle();
    final tile = find.ancestor(
      of: title,
      matching: find.byType(SwitchListTile),
    );
    expect(t.getSize(tile).height, lessThanOrEqualTo(50));
    final area = find
        .ancestor(of: tile, matching: find.byType(Scrollable))
        .first;
    expect(t.getBottomLeft(area).dy, lessThanOrEqualTo(584));
    const help = '登录系统时启动 Dayloom';
    expect(find.text(help), findsNothing);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(t.getCenter(title));
    await t.pump(const Duration(milliseconds: 600));
    await t.pumpAndSettle();
    expect(find.text(help), findsOneWidget);
    await mouse.removePointer();
    await t.pumpWidget(const SizedBox());
    p.dispose();
  });
  testWidgets('desktop title bar fits the minimum width', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 560);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Desktop.ready = true;
    addTearDown(() => Desktop.ready = false);
    final p = Planner();
    var hidden = false;
    await tester.pumpWidget(Dayloom(p, hide: () => hidden = true));
    await tester.pumpAndSettle();
    expect(find.byType(WindowCaption), findsOneWidget);
    expect(find.text('Dayloom'), findsOneWidget);
    final tray = find.byTooltip('收起到托盘');
    expect(
      tester.getCenter(tray).dx,
      lessThan(tester.getTopLeft(find.byType(WindowCaption)).dx),
    );
    await tester.tap(tray);
    expect(hidden, isTrue);
    await tester.pumpWidget(const SizedBox());
    p.dispose();
  });
  test(
    'upgrade copies the old file, preserves identity and never rolls back edits',
    () async {
      final root = await Directory.systemTemp.createTemp('dayloom-upgrade-');
      addTearDown(() => root.delete(recursive: true));
      final legacy = await Directory('${root.path}/legacy').create();
      final oldFile = File('${legacy.path}/planner.json');
      final sample = Entry(
        id: 'meeting',
        day: DateTime(2026, 12, 25),
        title: '会面',
        note: '旧记录',
        modified: 100,
      );
      final original = jsonEncode({
        'version': 1,
        'device': 'original',
        'entries': [sample],
        'auto': true,
        'pending': true,
        'theme': 'light',
      });
      await oldFile.writeAsString(original);
      final dest = await chooseStorage(
        Directory('${root.path}/Program Files'),
        legacy,
      );
      expect(dest.path, endsWith('UserData'));
      final p = Planner(directory: dest);
      await p.load(legacy: legacy);
      expect(p.device, 'original');
      expect(p.entries.single.toJson(), sample.toJson());
      expect(p.preset, WindowPreset.standard);
      p.preferences(
        theme: ThemeMode.dark,
        accent: 4,
        page: 2,
        window: WindowPreset.spacious,
        minutes: 30,
      );
      p.put([p.entries.single.change(done: true)]);
      p.dispose();
      final next = Planner(directory: dest);
      await next.load(legacy: legacy);
      expect(next.entries.single.done, true);
      expect(next.mode, ThemeMode.dark);
      expect(next.preset, WindowPreset.spacious);
      expect(next.startPage, 2);
      expect(next.accentIndex, 4);
      expect(next.syncMinutes, 30);
      expect(await oldFile.readAsString(), original);
      next.dispose();
      final blocked = File('${root.path}/blocked');
      await blocked.writeAsString('file');
      expect(
        (await chooseStorage(Directory(blocked.path), legacy)).path,
        legacy.path,
      );
    },
  );
  test('window stays inside work area at different display scales', () {
    for (final p in WindowPreset.values) {
      final s = p.fit(const Size(850, 600));
      expect(s.width, lessThanOrEqualTo(850));
      expect(s.height, lessThanOrEqualTo(600));
    }
  });
  testWidgets('rounded recurrence dropdown and custom startup page', (t) async {
    final p = Planner()..preferences(page: 1);
    await t.pumpWidget(Dayloom(p));
    await t.pumpAndSettle();
    expect(find.byTooltip('下月'), findsOneWidget);
    await t.tap(find.text('新建日程').first);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('不重复'));
    await t.pumpAndSettle();
    await t.tap(find.text('不重复'));
    await t.pumpAndSettle();
    await t.tap(find.text('每周一次，共 4 次'));
    await t.pumpAndSettle();
    expect(find.text('将创建 4 条可单独编辑的日程。'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    p.dispose();
  });
}
