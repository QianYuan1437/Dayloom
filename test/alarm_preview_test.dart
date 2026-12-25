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
  final base = DateTime(2035, 1, 1, 8);
  late DateTime now;
  late String? path;
  late bool allowed;
  late int androidUntil;
  final alarm = Entry(
    id: 'alarm_test',
    title: '测试闹钟',
    day: dateOnly(base),
    start: 481,
    end: 500,
    alert: AlertMode.alarm,
  );
  final sample =
      '${Directory.systemTemp.path}${Platform.pathSeparator}轻柔提示音.wav';

  setUp(() {
    now = base;
    path = sample;
    allowed = true;
    androidUntil = 0;
    calls.clear();
    messenger.setMockMethodCallHandler(Reminders.channel, (call) async {
      calls.add(call);
      if (call.method == 'testAlarm') {
        androidUntil = call.arguments['seconds'] == 0
            ? -1
            : now.millisecondsSinceEpoch + 10000;
      }
      if (call.method == 'cancelTest') androidUntil = 0;
      return <String, dynamic>{
        'notifications': allowed,
        if (call.method == 'pickRingtone' && path != null) 'path': path,
        'testUntil': androidUntil,
      };
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(Reminders.channel, null),
    );
  });
  Future<void> event(String name, dynamic payload) =>
      messenger.handlePlatformMessage(
        Reminders.channel.name,
        Reminders.channel.codec.encodeMethodCall(MethodCall(name, payload)),
        null,
      );
  Iterable<MethodCall> sent(String name) =>
      calls.where((call) => call.method == name);

  test(
    'desktop picker cancellation, persistence and reset never change synced data',
    () async {
      final dir = await Directory.systemTemp.createTemp('dayloom-tone');
      addTearDown(() => dir.delete(recursive: true));
      Planner create() => Planner(
        directory: dir,
        reminders: Reminders(android: false, now: () => now),
      );
      final p = create();
      await p.load();
      p.put([alarm]);
      final json = p.entries.single.toJson();
      await p.reminders.pickRingtone();
      expect(p.reminders.ringtone, '轻柔提示音.wav');
      path = null;
      await p.reminders.pickRingtone();
      expect(p.reminders.soundPath, sample);
      expect(p.entries.single.toJson(), json);
      p.dispose();
      final q = create();
      await q.load();
      expect(q.reminders.customRingtone, isTrue);
      expect(q.reminders.soundPath, sample);
      expect(q.entries.single.toJson(), json);
      q.reminders.start(q.reminderEntries);
      now = base.add(const Duration(minutes: 1));
      q.reminders.refresh(q.reminderEntries);
      expect(sent('show').single.arguments['soundPath'], sample);
      await q.reminders.resetRingtone();
      q.dispose();
      final last = create();
      await last.load();
      expect(last.reminders.customRingtone, isFalse);
      expect(last.reminders.soundPath, isEmpty);
      last.dispose();
    },
  );

  testWidgets(
    'desktop test can be snoozed without creating records or replacing a real alarm',
    (t) async {
      final r = Reminders(android: false, now: () => now);
      final p = Planner(reminders: r)..put([alarm]);
      r.start(p.entries);
      await r.pickRingtone();
      await r.preview.start();
      await r.preview.start();
      final first = sent('show').single.arguments;
      expect(first['id'], isNot(alarm.id));
      expect(first['soundPath'], sample);
      expect(first['test'], true);
      expect(first['ring'], true);
      expect(r.preview.ringing, true);
      await event('soundFallback', first);
      expect(r.soundFallback, true);
      await event('snooze', first);
      expect(r.preview.remaining, 600);
      expect(r.localSnoozes(p.entries), isEmpty);
      now = base.add(const Duration(minutes: 1));
      await t.pump(const Duration(minutes: 1));
      expect(sent('show').last.arguments['id'], alarm.id);
      r.refresh(p.entries);
      now = base.add(const Duration(minutes: 9, seconds: 59));
      await t.pump(const Duration(minutes: 8, seconds: 59));
      expect(r.preview.remaining, 1);
      now = base.add(const Duration(minutes: 10));
      await t.pump(const Duration(seconds: 1));
      expect(sent('show'), hasLength(3));
      final second = sent('show').last.arguments;
      expect(second['id'], isNot(first['id']));
      expect(r.preview.ringing, true);
      await event('stopped', first);
      expect(r.preview.ringing, true);
      await event('stopped', second);
      expect(r.preview.active, false);
      expect(p.entries.single.id, alarm.id);
      expect(sent('cancel'), isEmpty);
      p.dispose();
    },
  );

  testWidgets(
    'desktop delayed preview cancels, stops on mute, times out and respects disabled notifications',
    (t) async {
      final r = Reminders(android: false, now: () => now);
      final p = Planner(reminders: r);
      r.start([]);
      await r.preview.start(delayed: true);
      expect(r.preview.remaining, 10);
      await r.preview.cancel();
      now = now.add(const Duration(seconds: 10));
      await t.pump(const Duration(seconds: 10));
      expect(sent('show'), isEmpty);
      await r.preview.start(delayed: true);
      now = now.add(const Duration(seconds: 10));
      await t.pump(const Duration(seconds: 10));
      expect(sent('show').single.arguments['soundPath'], '');
      p.preferences(remindersOn: false);
      expect(
        sent('cancel').single.arguments,
        sent('show').single.arguments['id'],
      );
      p.preferences(remindersOn: true);
      await r.preview.start();
      await t.pump(const Duration(seconds: 60));
      expect(sent('cancel'), hasLength(2));
      expect(r.preview.active, isFalse);
      allowed = false;
      await r.preview.start();
      expect(sent('show'), hasLength(2));
      expect(r.preview.active, isFalse);
      expect(p.pending, false);
      p.dispose();
    },
  );

  testWidgets(
    'desktop settings apply a chosen file, show fallback and restore the default',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1080, 720);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final r = Reminders(android: false, now: () => now);
      final p = Planner(reminders: r);
      r.start([]);
      await t.pumpWidget(Dayloom(p));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await tap(find.text('设置'));
      await tap(find.text('系统默认铃声'));
      expect(find.text('轻柔提示音.wav'), findsOneWidget);
      await tap(find.text('立即测试'));
      final delivery = sent('show').single.arguments;
      expect(delivery['soundPath'], sample);
      await event('soundFallback', delivery);
      await t.pumpAndSettle();
      expect(find.textContaining('自选音频无法播放'), findsOneWidget);
      await tap(find.text('停止测试'));
      await tap(find.byTooltip('恢复系统默认铃声'));
      expect(find.text('系统默认铃声'), findsOneWidget);
      expect(r.soundFallback, isFalse);
      expect(p.pending, isFalse);
      await t.pumpWidget(const SizedBox());
      p.dispose();
    },
  );

  testWidgets(
    'Android test buttons use a separate native timer with countdown, stop and cancellation',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final r = Reminders(android: true, now: () => now)..snoozeMinutes = 15;
      final p = Planner(reminders: r);
      r.start([]);
      await t.pumpWidget(Dayloom(p));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label).first;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('设置');
      await tap('10 秒后');
      expect(sent('testAlarm').single.arguments, {'seconds': 10, 'snooze': 15});
      expect(find.textContaining('请锁屏'), findsOneWidget);
      await tap('取消测试');
      expect(sent('cancelTest'), hasLength(1));
      await tap('立即测试');
      expect(sent('testAlarm').last.arguments['seconds'], 0);
      expect(r.preview.ringing, true);
      await tap('停止测试');
      expect(sent('cancelTest'), hasLength(2));
      await event('testState', now.millisecondsSinceEpoch + 15000);
      expect(r.preview.remaining, 15);
      await event('testState', -1);
      expect(r.preview.ringing, true);
      await event('testState', 0);
      expect(r.preview.active, false);
      expect(sent('replace').every((e) => e.arguments.isEmpty == true), isTrue);
      expect(p.pending, false);
      expect(p.entries, isEmpty);
      await t.pumpWidget(const SizedBox());
      p.dispose();
    },
  );
}
