import 'dart:async';
import 'dart:io';
import 'package:dayloom/main.dart';
import 'package:dayloom/entry.dart';
import 'package:dayloom/oss.dart';
import 'package:dayloom/planner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

void main() {
  final today = dateOnly(DateTime.now());
  final item = Entry(
    id: 'a',
    title: '测试安排',
    day: today,
    start: 420,
    end: 480,
    note: '河滨公园',
  );
  const config = OssConfig(
    bucket: 'examplebucket',
    region: 'cn-shanghai',
    prefix: 'test',
    accessKeyId: 'example',
    accessKeySecret: 'placeholder',
  );
  test(
    'local atomic persistence, settings and tombstones without credentials',
    () async {
      final dir = await Directory.systemTemp.createTemp('dayloom-test');
      addTearDown(() => dir.delete(recursive: true));
      final p = Planner(directory: dir)..config = config;
      await p.load();
      p.preferences(auto: false, theme: ThemeMode.dark);
      p.put([item]);
      p.put([item.change(done: true)]);
      expect(p.storageError, isNull);
      p.dispose();
      final second = Planner(directory: dir);
      await second.load();
      expect(second.entries.single.done, isTrue);
      expect(second.device, p.device);
      expect(second.mode, ThemeMode.dark);
      expect(second.automatic, isFalse);
      second.put([item.change(deleted: true)]);
      second.dispose();
      final content = await File('${dir.path}/planner.json').readAsString();
      expect(content, isNot(contains('placeholder')));
      expect(content, isNot(contains(item.note)));
      final third = Planner(directory: dir);
      await third.load();
      expect(third.entries, isEmpty);
      third.dispose();
    },
  );
  test('overlap excludes endpoints, all day and self', () {
    Entry event(int a, int b) =>
        Entry(id: 'b', title: 'B', day: today, start: a, end: b);
    expect(item.overlaps(event(479, 490)), isTrue);
    expect(item.overlaps(event(480, 500)), isFalse);
    expect(item.overlaps(event(-1, -1)), isFalse);
    expect(item.overlaps(item), isFalse);
    expect(() => Entry.fromJson(event(20, 10).toJson()), throwsFormatException);
  });
  test('local edit during sync survives, next sync sends it', () async {
    final gate = Completer<void>();
    late List<RowData> sent;
    final p = Planner(
      exchange: (c, id, data) async {
        sent = data;
        await gate.future;
        return [...data, item.change(id: 'b').toJson()];
      },
    )..config = config;
    p.preferences(auto: false);
    p.put([item]);
    final syncing = p.sync();
    p.put([item.change(done: true)]);
    gate.complete();
    await syncing;
    expect(sent.single['done'], false);
    expect(p.pending, true);
    expect(p.entries.length, 2);
    expect(p.entries.singleWhere((e) => e.id == 'a').done, isTrue);
    await p.sync();
    expect(sent.singleWhere((e) => e['id'] == 'a')['done'], true);
    expect(p.pending, false);
    p.dispose();
  });
  test('offline failure preserves changes and hides raw exceptions', () async {
    final p = Planner(
      exchange: (c, id, data) async => throw Exception(c.accessKeySecret),
    )..config = config;
    p.put([item]);
    await p.sync();
    expect(p.entries.single.title, item.title);
    expect(p.pending, isTrue);
    expect(p.syncError, isNot(contains(config.accessKeySecret)));
    p.dispose();
  });
  for (final w in [360, 800, 1180]) {
    testWidgets('navigate, add, complete, search, delete and undo at $w', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(w.toDouble(), 790);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final p = Planner();
      await t.pumpWidget(Dayloom(p));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await tap(find.text('添加第一项安排'));
      await t.enterText(find.byType(TextField).first, item.title);
      await tap(find.text('全天'));
      await tap(find.text('保存日程'));
      expect(p.entries.single.allDay, isTrue);
      await tap(find.byTooltip('标记完成'));
      expect(p.entries.single.done, true);
      await tap(find.text('月历'));
      expect(find.byTooltip('下月'), findsOneWidget);
      await tap(find.text('记录'));
      await t.enterText(find.byType(TextField), 'zz');
      await t.pumpAndSettle();
      expect(find.text(item.title), findsNothing);
      await t.enterText(find.byType(TextField), '测试');
      await t.pumpAndSettle();
      await tap(find.text(item.title));
      await tap(find.text('删除'));
      await t.tap(find.text('删除').last);
      await t.pumpAndSettle();
      expect(p.entries, isEmpty);
      await tap(find.text('撤销'));
      expect(p.entries.single.done, true);
      await tap(find.text('设置'));
      await tap(find.text('跟随系统'));
      await tap(find.text('深色'));
      expect(p.mode, ThemeMode.dark);
      await tap(find.text('连接 OSS'));
      await tap(find.text('保存并同步'));
      expect(
        find.textContaining('Bucket 名称', findRichText: true),
        findsWidgets,
      );
      expect(p.config, isNull);
      await t.pumpWidget(const SizedBox());
      p.dispose();
    });
  }
}
