import 'dart:async';
import 'dart:io';

import 'package:dayloom/entry.dart';
import 'package:dayloom/main.dart';
import 'package:dayloom/planner.dart';
import 'package:dayloom/reminders.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final base = DateTime(2032, 2, 28);
  late DateTime now;
  final sample = Entry(
    id: 'item',
    day: base,
    title: '评审',
    start: 9 * 60 + 5,
    end: 640,
    category: 2,
    note: '不应展示的私人备注',
    alert: AlertMode.alarm,
  );
  TodoBoard board([TargetPlatform platform = TargetPlatform.windows]) =>
      TodoBoard(platform: platform, now: () => now);
  Map getUpdate() =>
      calls.lastWhere((e) => e.method == 'update').arguments as Map;
  Future<dynamic> deliver(String name, [Object? data]) async {
    const channel = TodoBoard.channel;
    dynamic result;
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(name, data)),
      (bytes) {
        if (bytes != null) result = channel.codec.decodeEnvelope(bytes);
      },
    );
    return result;
  }

  setUp(() {
    calls.clear();
    now = base;
    messenger.setMockMethodCallHandler(TodoBoard.channel, (call) async {
      calls.add(call);
      if (call.method == 'pin') return {'requested': true};
      return {'pinned': call.arguments?['enabled'] ?? true, 'supported': true};
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(TodoBoard.channel, null),
    );
  });

  test(
    'desktop only sends visible pending items, in order, without notes or credentials',
    () async {
      final b = board();
      final p = Planner(board: b);
      p.put([
        sample,
        Entry(id: 'all', title: '全天', day: base),
        sample.change(id: 'old', day: addDays(base, -1)),
        sample.change(id: 'end', day: addDays(base, 6)),
        sample.change(id: 'later', day: addDays(base, 7)),
        sample.change(id: 'done', done: true),
        sample.change(id: 'removed', deleted: true),
      ]);
      b.start(p);
      await b.pending;
      expect(getUpdate()['enabled'], isFalse);
      expect(getUpdate()['items'], isEmpty);
      b.configure(pin: true);
      p.preferences(theme: ThemeMode.dark, accent: 2);
      await b.pending;
      final update = getUpdate();
      expect(update['dark'], true);
      expect(update['days'], 7);
      expect(update.toString(), isNot(contains(sample.note)));
      final list = update['items'] as List;
      expect(list.map((e) => e['id']), ['all', 'item', 'end']);
      expect(list[0]['time'], '全天');
      expect(list[1]['time'], '09:05');
      expect(
        list[1].keys,
        unorderedEquals(['id', 'title', 'day', 'time', 'color', 'modified']),
      );
      b.configure(range: 1, percent: 0);
      await b.pending;
      expect(getUpdate()['opacity'], 0);
      expect(getUpdate()['items'], hasLength(2));
      now = addDays(base, 1);
      b.update();
      await b.pending;
      expect(getUpdate()['today'], '2032-02-29');
      expect(getUpdate()['items'], isEmpty);
      await b.resetPosition();
      expect(calls.last.method, 'resetPosition');
      expect(await deliver('unpin'), true);
      await b.pending;
      expect(b.enabled, false);
      expect(getUpdate()['items'], isEmpty);
      p.dispose();
    },
  );

  test(
    'pin, range and opacity survive a local restart and never enter synced records',
    () async {
      final dir = await Directory.systemTemp.createTemp('dayloom-board');
      addTearDown(() => dir.delete(recursive: true));
      final p = Planner(board: board(), directory: dir);
      await p.load();
      p.board.start(p);
      p.board.configure(
        pin: true,
        range: 1,
        percent: 0,
        lock: true,
        size: 21,
        color: 0xffb7f6d8,
      );
      await p.board.pending;
      expect(p.pending, isFalse);
      p.put([sample]);
      final row = p.entries.single.toJson();
      await p.board.pending;
      p.dispose();
      final q = Planner(board: board(), directory: dir);
      await q.load();
      q.board.start(q);
      await q.board.pending;
      expect(q.board.settings, {
        'enabled': true,
        'days': 1,
        'opacity': 0,
        'locked': true,
        'fontSize': 21,
        'textColor': 0xffb7f6d8,
      });
      expect(getUpdate()['enabled'], true);
      expect(q.entries.single.toJson(), row);
      expect(row.containsKey('board'), false);
      q.dispose();
    },
  );

  test(
    'widget completion cannot toggle an item twice or complete a stale revision',
    () async {
      final b = board(TargetPlatform.android);
      final p = Planner(board: b)..put([sample]);
      b.start(p);
      await b.pending;
      final old = getUpdate()['items'].first;
      p.put([sample.change(day: addDays(base, 1))]);
      expect(await deliver('complete', old), false);
      expect(p.entries.single.done, false);
      final updated = getUpdate()['items'].first;
      expect(await deliver('complete', updated), true);
      expect(getUpdate()['items'], isEmpty);
      expect(p.entries.single.done, true);
      expect(p.entries.single.alertAt, isNull);
      expect(await deliver('complete', updated), false);
      expect(p.entries.single.done, true);
      p.dispose();
    },
  );

  test(
    'headless completion waits for removal of the alarm and refreshes the widget',
    () async {
      final hold = Completer<void>();
      final called = Completer<void>();
      messenger.setMockMethodCallHandler(Reminders.channel, (call) async {
        if (call.method == 'replace' && call.arguments.isEmpty == true) {
          called.complete();
          await hold.future;
        }
        return {'notifications': true};
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(Reminders.channel, null),
      );
      final p = Planner(
        board: board(TargetPlatform.android),
        reminders: Reminders(android: true),
      )..put([sample]);
      p.reminders.start(p.entries);
      p.board.start(p);
      await p.board.pending;
      bool finished = false;
      final job = deliver(
        'complete',
        getUpdate()['items'].first,
      ).whenComplete(() => finished = true);
      await called.future.timeout(const Duration(seconds: 3));
      await p.board.pending;
      expect(finished, isFalse);
      expect(getUpdate()['items'], isEmpty);
      hold.complete();
      expect(await job, true);
      p.dispose();
    },
  );

  test(
    'a running Android engine publishes again on launcher refresh and at midnight',
    () async {
      final b = board(TargetPlatform.android);
      final p = Planner(board: b)
        ..put([sample, sample.change(id: 'next', day: addDays(base, 1))]);
      b.start(p);
      await b.pending;
      final count = calls.length;
      expect(await deliver('refresh'), true);
      expect(calls.length, count + 1);
      now = addDays(base, 1);
      expect(await deliver('refresh'), true);
      expect(getUpdate()['today'], '2032-02-29');
      expect(getUpdate()['items'].single['id'], 'next');
      p.dispose();
    },
  );

  test('Android manual add fallback leaves local preferences intact', () async {
    messenger.setMockMethodCallHandler(TodoBoard.channel, (call) async {
      expect(call.method, 'update');
      return {'pinned': false, 'supported': false};
    });
    final b = board(TargetPlatform.android);
    final p = Planner(board: b);
    b.start(p);
    await b.pending;
    expect(await b.requestPin(), false);
    expect(p.pending, isFalse);
    expect(b.error, isNull);
    p.dispose();
  });

  test(
    'locked Windows layout never resets and changes repaint independently',
    () async {
      final b = board();
      final p = Planner(board: b);
      b.start(p);
      b.configure(pin: true);
      await b.pending;
      expect(getUpdate()['fontSize'], 15);
      expect(getUpdate()['textColor'], 0);
      b.configure(size: 44);
      await b.pending;
      expect(getUpdate()['fontSize'], 22);
      b.configure(color: 0xfffbc678);
      await b.pending;
      expect(getUpdate()['textColor'], 0xfffbc678);
      b.configure(lock: true);
      await b.pending;
      expect(getUpdate()['locked'], true);
      await b.resetPosition();
      expect(calls.last.method, 'update');
      b.configure(lock: false, color: 0, size: 4);
      await b.pending;
      expect(getUpdate()['fontSize'], 12);
      expect(getUpdate()['textColor'], 0);
      await b.resetPosition();
      expect(calls.last.method, 'resetPosition');
      p.dispose();
    },
  );

  testWidgets('Windows settings validate custom color and lock placement', (
    t,
  ) async {
    t.view.physicalSize = const Size(1080, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final p = Planner(board: board());
    p.board.start(p);
    p.board.configure(pin: true);
    await t.pumpWidget(Dayloom(p));
    await t.pumpAndSettle();
    await t.tap(find.text('设置'));
    await t.pumpAndSettle();
    await Scrollable.ensureVisible(
      t.element(find.text('锁定位置和大小')),
      alignment: 0.4,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('锁定位置和大小'));
    await t.pumpAndSettle();
    expect(p.board.locked, true);
    expect(find.text('重置位置和大小'), findsNothing);
    await t.tap(find.text('跟随主题').last);
    await t.pumpAndSettle();
    final input = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await t.enterText(input, 'x55');
    await t.pumpAndSettle();
    expect(find.text('请输入 6 位十六进制颜色'), findsOneWidget);
    await t.enterText(input, '#8476DA');
    await t.pumpAndSettle();
    await t.tap(find.text('应用').last);
    await t.pumpAndSettle();
    expect(getUpdate()['textColor'], 0xff8476da);
    await t.pumpWidget(const SizedBox());
    p.dispose();
  });

  testWidgets('multiple saves from the Windows editor repaint a pinned card', (
    t,
  ) async {
    t.view.physicalSize = const Size(1080, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final b = TodoBoard(platform: TargetPlatform.windows);
    final p = Planner(board: b);
    b.start(p);
    b.configure(pin: true, percent: 20);
    await t.pumpWidget(Dayloom(p));
    await t.pumpAndSettle();
    for (final title in ['周报', '整理资料', '订票']) {
      await t.tap(find.text('新建日程'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, title);
      await t.tap(find.widgetWithText(SwitchListTile, '全天'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('保存日程'));
      await t.pumpAndSettle();
      await t.tap(find.text('保存日程'));
      await t.pumpAndSettle();
      final update = getUpdate();
      final items = update['items'] as List;
      expect(items, hasLength(p.entries.length));
      expect(
        items.singleWhere((e) => e['id'] == update['revealId'])['title'],
        title,
      );
    }
    expect(p.entries, hasLength(3));
    await t.pumpWidget(const SizedBox());
    p.dispose();
  });

  test(
    'rapid saves reveal the most recent change, static refresh keeps page',
    () async {
      final b = board();
      final p = Planner(board: b);
      b.start(p);
      b.configure(pin: true, percent: 0);
      await b.pending;
      calls.clear();
      for (int i = 0; i < 8; i++) {
        p.put([sample.change(id: 'id$i')]);
      }
      await b.pending;
      expect(calls.length, 1);
      expect(getUpdate()['items'], hasLength(8));
      expect(getUpdate()['revealId'], 'id7');
      b.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await b.pending;
      expect(calls.length, 2);
      expect(getUpdate().containsKey('revealId'), false);
      p.put([sample.change(id: 'tomorrow', day: addDays(base, 1))]);
      await b.pending;
      expect(getUpdate()['revealId'], 'tomorrow');
      p.put([sample.change(id: 'tomorrow', done: true)]);
      await b.pending;
      expect(getUpdate().containsKey('revealId'), false);
      b.configure(range: 1);
      await b.pending;
      expect(getUpdate().containsKey('revealId'), false);
      p.dispose();
    },
  );

  test(
    'Windows refresh recovers after a failed native draw without another edit',
    () async {
      final b = board();
      final p = Planner(board: b);
      b.start(p);
      b.configure(pin: true);
      await b.pending;
      calls.clear();
      messenger.setMockMethodCallHandler(TodoBoard.channel, (c) async {
        calls.add(c);
        if (calls.length == 1) throw PlatformException(code: 'widget');
        return {'pinned': true};
      });
      p.put([sample]);
      await b.pending;
      expect(calls, hasLength(2));
      expect(getUpdate()['revealId'], sample.id);
      expect(b.error, isNull);
      p.dispose();
    },
  );

  test('stalled Windows draw cannot hold later saves indefinitely', () async {
    final b = board();
    final p = Planner(board: b);
    b.start(p);
    b.configure(pin: true);
    await b.pending;
    calls.clear();
    final started = Completer<void>();
    final blocked = Completer<void>();
    messenger.setMockMethodCallHandler(TodoBoard.channel, (c) async {
      calls.add(c);
      if (calls.length == 1) {
        started.complete();
        await blocked.future;
      }
      return {'pinned': true};
    });
    p.put([sample]);
    await started.future.timeout(const Duration(seconds: 1));
    p.put([sample.change(id: 'added', modified: 2100000000000000)]);
    await b.pending.timeout(const Duration(seconds: 4));
    expect(getUpdate()['revealId'], 'added');
    expect(getUpdate()['items'], hasLength(2));
    blocked.complete();
    await Future<void>.delayed(Duration.zero);
    expect(b.error, isNull);
    p.dispose();
  });

  testWidgets('Windows title pin, add, open, unpin and restore on desktop', (
    t,
  ) async {
    t.view.physicalSize = const Size(1060, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    int shown = 0;
    final p = Planner(board: board())..put([sample]);
    p.board.start(
      p,
      show: () async {
        shown++;
      },
    );
    await t.pumpWidget(Dayloom(p));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('固定待办到桌面'));
    await t.pumpAndSettle();
    expect(p.board.enabled, true);
    await deliver('open', getUpdate()['items'].first);
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      sample.title,
    );
    Navigator.of(t.element(find.byType(TextField).first)).pop();
    await t.pumpAndSettle();
    await deliver('add');
    await t.pumpAndSettle();
    expect(shown, 2);
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    await t.pumpWidget(const SizedBox());
    p.dispose();
  });

  testWidgets(
    'Android settings request launcher pinning and allow transparent backgrounds',
    (t) async {
      t.view.physicalSize = const Size(360, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final p = Planner(board: board(TargetPlatform.android));
      p.board.start(p);
      p.board.configure(percent: 0);
      await t.pumpWidget(Dayloom(p));
      await t.pumpAndSettle();
      expect(getUpdate()['opacity'], 0);
      expect(getUpdate().containsKey('locked'), false);
      expect(getUpdate().containsKey('fontSize'), false);
      expect(getUpdate().containsKey('textColor'), false);
      await t.tap(find.text('设置'));
      await t.pumpAndSettle();
      final f = find.textContaining('添加').last;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
      expect(calls.last.method, 'pin');
      expect(p.pending, isFalse);
      await t.pumpWidget(const SizedBox());
      p.dispose();
    },
  );
}
