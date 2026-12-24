import 'dart:async';
import 'package:dayloom/android_sync.dart';
import 'package:dayloom/oss.dart';
import 'package:dayloom/planner.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const config = OssConfig(
    bucket: 'examplebucket',
    region: 'cn-shanghai',
    prefix: 'test',
    accessKeyId: 'example',
    accessKeySecret: 'placeholder',
  );
  const channel = MethodChannel('dayloom/background_sync');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  Future<void> runJob() async {
    final result = await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('sync')),
      null,
    );
    expect(channel.codec.decodeEnvelope(result!), true);
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => channel.setMethodCallHandler(null));
  });

  test('only schedules a connected account and cancels stale work', () async {
    final intervals = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'schedule');
      intervals.add(call.arguments as int);
      return true;
    });
    var calls = 0;
    final p = Planner(
      exchange: (_, _, rows) async {
        calls++;
        return rows;
      },
    );
    addTearDown(p.dispose);
    await AndroidSync.connect(p);
    expect(intervals, [0]);
    expect(await p.configure(config), true);
    expect(intervals, [0, 15]);
    p.preferences(minutes: 15);
    p.preferences(minutes: 30);
    await runJob();
    expect(calls, 1);
    p.preferences(background: false);
    await runJob();
    expect(calls, 1);
    p.preferences(background: true);
    p.preferences(auto: false);
    await runJob();
    expect(calls, 1);
    p.preferences(auto: true);
    await Future<void>.delayed(Duration.zero);
    expect(await p.configure(null), true);
    await runJob();
    expect(calls, 2);
    expect(intervals, [0, 15, 30, 0, 30, 0, 30, 0]);
  });

  test(
    'registration failures appear in settings until the next success',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.arguments == 0,
      );
      final p = Planner();
      addTearDown(p.dispose);
      await AndroidSync.connect(p);
      await p.configure(config);
      await Future<void>.delayed(Duration.zero);
      expect(AndroidSync.error.value, isNotNull);
      p.preferences(background: false);
      await Future<void>.delayed(Duration.zero);
      expect(AndroidSync.error.value, isNull);
    },
  );

  test('a job does not race a foreground sync or reset its timer', () async {
    final gate = Completer<void>();
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    final p = Planner(
      exchange: (_, _, rows) async {
        calls++;
        await gate.future;
        return rows;
      },
    );
    addTearDown(p.dispose);
    await AndroidSync.connect(p);
    await p.configure(config);
    final foreground = p.sync();
    await runJob();
    expect(calls, 1);
    gate.complete();
    await foreground;
    expect(p.busy, false);
  });
}
