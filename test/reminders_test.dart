import 'dart:async';
import 'dart:io';
import 'package:dayloom/android_sync.dart';
import 'package:dayloom/entry.dart';
import 'package:dayloom/main.dart';
import 'package:dayloom/oss.dart';
import 'package:dayloom/planner.dart';
import 'package:dayloom/reminders.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final day = DateTime(2096, 3, 1);
  final alarm = Entry(
    id: 'one',
    day: day,
    title: '复诊',
    start: 5,
    end: 65,
    note: '不在通知中显示的备注',
    alert: AlertMode.alarm,
    alertMinutes: 15,
  );
  final notice = Entry(
    id: 'two',
    day: day,
    title: '报销',
    alert: AlertMode.notification,
    alertMinutes: 540,
  );
  final calls = <MethodCall>[];
  const permissions = {'notifications': true, 'exact': true};
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(Reminders.channel, (call) async {
      calls.add(call);
      return permissions;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(Reminders.channel, null),
    );
  });

  test(
    'local time crosses midnight and leap day, old records stay unchanged',
    () {
      expect(alarm.alertAt, DateTime(2096, 2, 29, 23, 50));
      expect(notice.alertAt, DateTime(2096, 3, 1, 9));
      expect(
        alarm.change(day: addDays(day, 7)).alertAt,
        DateTime(2096, 3, 7, 23, 50),
      );
      expect(alarm.change(done: true).alertAt, isNull);
      expect(alarm.change(deleted: true).toJson(), isNot(contains('reminder')));
      expect(Entry.fromJson(alarm.toJson()).toJson(), alarm.toJson());
      final legacy = alarm.toJson()..remove('reminder');
      expect(Entry.fromJson(legacy).toJson(), legacy);
      expect(Entry.fromJson(legacy).alertAt, isNull);
      for (final bad in [-1, 1440, '2', false]) {
        expect(
          () => Entry.fromJson({
            ...notice.toJson(),
            'reminder': {'mode': 'alarm', 'minutes': bad},
          }),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'device mute is local and modifying a reminder survives disk reload',
    () async {
      final dir = await Directory.systemTemp.createTemp('dayloom-alarm');
      addTearDown(() => dir.delete(recursive: true));
      final first = Planner(directory: dir);
      await first.load();
      first.put([alarm, notice]);
      first.preferences(remindersOn: false, snoozeMinutes: 15);
      expect(first.reminderEntries, isEmpty);
      first.dispose();
      final next = Planner(directory: dir);
      await next.load();
      expect(next.remindersOn, isFalse);
      expect(next.reminders.snoozeMinutes, 15);
      next.preferences(remindersOn: true);
      expect(next.reminderEntries.first.alertAt, notice.alertAt);
      expect(next.reminderEntries.last.alert, AlertMode.alarm);
      expect(next.entries.last.toJson(), isNot(contains('remindersOn')));
      next.dispose();
    },
  );

  testWidgets(
    'desktop timer in tray delivers once, ignores past imports and cancels active alerts',
    (t) async {
      var now = alarm.alertAt!.subtract(const Duration(seconds: 5));
      final r = Reminders(android: false, now: () => now);
      final p = Planner(reminders: r)..inBackground = true;
      r.start([]);
      p.put([alarm, notice, alarm.change(id: 'old', day: addDays(day, -1))]);
      p.put([alarm.change(done: true)]);
      p.put([alarm]);
      now = alarm.alertAt!;
      await t.pump(const Duration(seconds: 5));
      r.refresh(p.reminderEntries);
      await t.pump();
      final shown = calls.where((e) => e.method == 'show').single;
      expect(shown.arguments['id'], alarm.id);
      expect(shown.arguments['ring'], isTrue);
      expect(shown.arguments.toString(), isNot(contains(alarm.note)));
      p.put([alarm.change(deleted: true)]);
      await t.pump();
      expect(
        calls.where((e) => e.method == 'cancel').single.arguments,
        alarm.id,
      );
      p.preferences(remindersOn: false);
      now = notice.alertAt!;
      await t.pump(const Duration(hours: 10));
      expect(calls.where((e) => e.method == 'show'), hasLength(1));
      p.dispose();
    },
  );

  testWidgets(
    'moving an alarm replaces the original time and stale wake-ups do not ring',
    (t) async {
      var now = alarm.alertAt!.subtract(const Duration(minutes: 1));
      final r = Reminders(android: false, now: () => now);
      r.start([alarm]);
      final moved = alarm.change(day: addDays(day, 1));
      r.update([moved]);
      now = alarm.alertAt!;
      await t.pump(const Duration(minutes: 1));
      expect(calls.where((c) => c.method == 'show'), isEmpty);
      now = moved.alertAt!.add(const Duration(minutes: 8));
      await t.pump(const Duration(minutes: 1));
      expect(
        calls.where((c) => c.method == 'show').single.arguments['ring'],
        false,
      );
      r.dispose();
    },
  );

  test(
    'Android replacements honor edits, disconnect-independent local reminders and undo',
    () async {
      final r = Reminders(android: true);
      final p = Planner(reminders: r);
      r.start(p.reminderEntries);
      p.put([alarm, notice]);
      p.put([alarm.change(done: true), notice.change(deleted: true)]);
      p.put([notice]);
      await r.pending;
      final batches = calls
          .where((c) => c.method == 'replace')
          .map((c) => c.arguments as List)
          .toList();
      expect(batches.map((items) => items.length), [0, 2, 0, 1]);
      expect(batches[1].last['at'], '2096-02-29T23:50:00.000');
      expect(batches.last.single['ring'], false);
      expect(batches.last.single['at'], '2096-03-01T09:00:00.000');
      p.dispose();
    },
  );

  test(
    'headless OSS job waits for native scheduling before the engine can close',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      const sync = MethodChannel('dayloom/background_sync');
      final received = Completer<void>();
      final release = Completer<void>();
      messenger.setMockMethodCallHandler(sync, (call) async => true);
      addTearDown(() {
        messenger.setMockMethodCallHandler(sync, null);
        sync.setMethodCallHandler(null);
      });
      messenger.setMockMethodCallHandler(Reminders.channel, (call) async {
        if (call.method == 'replace' && (call.arguments as List).isNotEmpty) {
          received.complete();
          await release.future;
        }
        return permissions;
      });
      final p = Planner(
        reminders: Reminders(android: true),
        exchange: (_, _, _) async => [alarm.toJson()],
      );
      p.reminders.start([]);
      await AndroidSync.connect(p);
      await p.configure(
        const OssConfig(
          region: 'cn-shanghai',
          bucket: 'examplebucket',
          prefix: 'test',
          accessKeyId: 'mock',
          accessKeySecret: 'mock',
        ),
      );
      var finished = false;
      final job = messenger
          .handlePlatformMessage(
            sync.name,
            sync.codec.encodeMethodCall(const MethodCall('sync')),
            null,
          )
          .whenComplete(() => finished = true);
      await received.future.timeout(const Duration(seconds: 3));
      expect(finished, isFalse);
      release.complete();
      await job;
      expect(p.entries.single.alertAt, alarm.alertAt);
      p.dispose();
    },
  );

  test(
    'permission request waits for initial Android status and stays opt-in',
    () async {
      final service = Reminders(android: true);
      messenger.setMockMethodCallHandler(Reminders.channel, (call) async {
        calls.add(call);
        return {'notifications': call.method == 'request', 'exact': false};
      });
      service.start([alarm]);
      await service.request();
      expect(calls.map((e) => e.method), ['replace', 'request']);
      expect(service.notifications, isTrue);
      expect(service.exact, isFalse);
      await service.request();
      await service.settings('exact');
      expect(calls.where((c) => c.method == 'request'), hasLength(1));
      expect(calls.last.arguments, 'exact');
      service.dispose();
    },
  );

  Future<void> snooze(MethodCall original) async {
    await messenger.handlePlatformMessage(
      Reminders.channel.name,
      Reminders.channel.codec.encodeMethodCall(
        MethodCall('snooze', {
          'id': original.arguments['id'],
          'at': original.arguments['at'],
        }),
      ),
      null,
    );
  }

  test(
    'desktop snooze is written to local storage without changing the synced entry',
    () async {
      final dir = await Directory.systemTemp.createTemp('dayloom-snooze');
      addTearDown(() => dir.delete(recursive: true));
      var now = alarm.alertAt!.subtract(const Duration(seconds: 1));
      Planner create() => Planner(
        directory: dir,
        reminders: Reminders(android: false, now: () => now),
      );
      final first = create();
      await first.load();
      first.put([alarm]);
      final json = first.entries.single.toJson();
      first.reminders.start(first.reminderEntries);
      now = alarm.alertAt!;
      first.reminders.refresh(first.reminderEntries);
      await snooze(calls.singleWhere((e) => e.method == 'show'));
      first.dispose();
      final second = create();
      await second.load();
      second.reminders.start(second.reminderEntries);
      expect(second.entries.single.toJson(), json);
      expect(second.reminders.localSnoozes(second.entries).keys, [alarm.id]);
      second.preferences(remindersOn: false);
      second.dispose();
      final third = create();
      await third.load();
      third.preferences(remindersOn: true);
      third.reminders.start(third.reminderEntries);
      expect(third.reminders.localSnoozes(third.entries), isEmpty);
      third.dispose();
    },
  );

  testWidgets(
    'desktop snooze is local, repeatable and survives refresh and restart',
    (t) async {
      final at = alarm.alertAt!;
      var now = at.subtract(const Duration(seconds: 2));
      final r = Reminders(android: false, now: () => now);
      final p = Planner(reminders: r)..put([alarm]);
      p.preferences(snoozeMinutes: 5);
      r.start(p.reminderEntries);
      now = at;
      await t.pump(const Duration(seconds: 2));
      final original = calls.singleWhere((e) => e.method == 'show');
      expect(original.arguments['snooze'], 5);
      await snooze(original);
      await snooze(original);
      final state = r.localSnoozes(p.entries);
      expect(state.keys, [alarm.id]);
      expect(p.entries.single.alertAt, at);
      expect(p.entries.single.toJson(), isNot(contains('snoozes')));
      expect(r.localSnoozes([alarm.change(done: true)]), isEmpty);
      p.dispose();

      final resumed = Reminders(android: false, now: () => now);
      resumed.restoreSnoozes(state);
      resumed.start([alarm]);
      now = at.add(const Duration(minutes: 4));
      resumed.refresh([alarm]);
      await t.pump(const Duration(minutes: 4));
      expect(calls.where((e) => e.method == 'show'), hasLength(1));
      now = at.add(const Duration(minutes: 5));
      await t.pump(const Duration(minutes: 1));
      final deliveries = calls.where((e) => e.method == 'show').toList();
      expect(deliveries, hasLength(2));
      expect(deliveries.last.arguments['at'], now.toIso8601String());
      await snooze(original); // A late action from the first toast is obsolete.
      expect(resumed.localSnoozes([alarm]), isEmpty);
      await snooze(deliveries.last);
      expect(resumed.localSnoozes([alarm]), isNotEmpty);
      resumed.update([alarm.change(done: true)]);
      resumed.update([alarm]);
      now = now.add(const Duration(minutes: 10));
      await t.pump(const Duration(minutes: 10));
      expect(calls.where((e) => e.method == 'show'), hasLength(2));
      resumed.dispose();
    },
  );

  testWidgets(
    'edits and mute discard pending desktop snoozes and stale callbacks',
    (t) async {
      for (final updated in <List<Entry>>[
        [],
        [alarm.change(day: addDays(day, 1))],
        [alarm.change(done: true)],
      ]) {
        calls.clear();
        var now = alarm.alertAt!.subtract(const Duration(seconds: 1));
        final r = Reminders(android: false, now: () => now);
        r.start([alarm]);
        now = alarm.alertAt!;
        await t.pump(const Duration(seconds: 1));
        final shown = calls.singleWhere((e) => e.method == 'show');
        await snooze(shown);
        r.update(updated);
        await snooze(shown);
        now = now.add(const Duration(minutes: 10));
        await t.pump(const Duration(minutes: 10));
        expect(calls.where((e) => e.method == 'show'), hasLength(1));
        expect(r.localSnoozes([alarm]), isEmpty);
        r.dispose();
      }
    },
  );

  testWidgets(
    'Android settings handle permissions, custom sound and rescheduling on a narrow screen',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 720);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      var fullScreen = false, custom = false;
      messenger.setMockMethodCallHandler(Reminders.channel, (call) async {
        calls.add(call);
        if (call.method == 'settings' && call.arguments == 'fullScreen') {
          fullScreen = true;
        }
        if (call.method == 'pickRingtone') custom = true;
        if (call.method == 'resetRingtone') custom = false;
        return {
          ...permissions,
          'fullScreen': fullScreen,
          'customRingtone': custom,
          'ringtone': custom ? '很长很长的自定义铃声文件名称用于测试窄屏幕.wav' : '系统默认铃声',
        };
      });
      final r = Reminders(android: true);
      final p = Planner(reminders: r)..put([alarm]);
      r.start(p.reminderEntries);
      await t.pumpWidget(Dayloom(p));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await tap(find.text('设置'));
      await tap(find.text('允许锁屏全屏显示'));
      expect(r.fullScreen, isTrue);
      await tap(find.text('系统默认铃声'));
      expect(r.customRingtone, isTrue);
      await tap(find.byTooltip('恢复系统默认铃声'));
      expect(r.customRingtone, isFalse);
      await tap(find.text('10 分钟'));
      await tap(find.text('30 分钟'));
      expect(r.snoozeMinutes, 30);
      expect(
        calls.lastWhere((e) => e.method == 'replace').arguments.first['snooze'],
        30,
      );
      await t.pumpWidget(const SizedBox());
      p.dispose();
    },
  );

  testWidgets('cold Android notification opens the matching entry once', (
    t,
  ) async {
    final r = Reminders(android: true);
    final p = Planner(reminders: r)..put([alarm, notice]);
    r.start(p.reminderEntries);
    await messenger.handlePlatformMessage(
      Reminders.channel.name,
      Reminders.channel.codec.encodeMethodCall(MethodCall('open', alarm.id)),
      null,
    );
    await t.pumpWidget(Dayloom(p));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      alarm.title,
    );
    expect(find.text('提前 15 分钟'), findsOneWidget);
    expect(r.openId.value, isNull);
    await t.pumpWidget(const SizedBox());
    p.dispose();
  });

  testWidgets(
    'narrow editor saves a reminder and switches between all-day and timed entries',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 660);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final p = Planner();
      await t.pumpWidget(Dayloom(p));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label).first;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('添加第一项安排');
      await t.enterText(find.byType(TextField).first, '散步');
      await tap('不提醒');
      await tap('闹钟响铃');
      await tap('开始时');
      await tap('提前 15 分钟');
      await tap('全天');
      expect(find.text('当天 09:00'), findsOneWidget);
      await tap('全天');
      expect(find.text('提前 15 分钟'), findsOneWidget);
      await tap('保存日程');
      expect(p.entries.single.alert, AlertMode.alarm);
      expect(p.entries.single.alertMinutes, 15);
      await t.pumpWidget(const SizedBox());
      p.dispose();
    },
  );
}
