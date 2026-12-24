import 'dart:async';
import 'dart:io';
import 'package:dayloom/oss.dart';
import 'package:dayloom/planner.dart';
import 'package:dayloom/updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only a newer stable release is offered', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: $appVersion+'),
    );
    expect(newerVersion('v1.10.0', current: '1.9.9'), isTrue);
    expect(newerVersion('v$appVersion'), isFalse);
    expect(newerVersion('0.99.0'), isFalse);
    expect(() => newerVersion('v20.0.0-beta'), throwsFormatException);
    expect(() => newerVersion('https://example.com'), throwsFormatException);
  });

  test(
    'overlapping release checks share a request and recover on retry',
    () async {
      final response = Completer<String>();
      var count = 0;
      final r = ReleaseCheck(
        fetch: () async {
          if (++count == 1) return response.future;
          return 'v99.0.0';
        },
      );
      final pending = r.check();
      await r.check();
      expect(count, 1);
      response.completeError(const SocketException('offline'));
      await pending;
      expect(r.error, isNotNull);
      expect(r.busy, isFalse);
      await r.check();
      expect(r.available, 'v99.0.0');
      expect(r.error, isNull);
      r.dispose();
    },
  );

  testWidgets('automatic update checks repeat daily until disabled', (t) async {
    var calls = 0;
    final r = ReleaseCheck(
      fetch: () async {
        calls++;
        return 'v$appVersion';
      },
    );
    r.automatic(true);
    await t.pump();
    await t.pump(const Duration(days: 1));
    expect(calls, 2);
    r.automatic(false);
    await t.pump(const Duration(days: 1));
    expect(calls, 2);
    r.dispose();
  });

  testWidgets(
    'background timer obeys both switches, manual sync stays available',
    (t) async {
      var calls = 0;
      final p =
          Planner(
              exchange: (config, device, entries) async {
                calls++;
                return entries;
              },
            )
            ..config = const OssConfig(
              region: 'cn-shanghai',
              bucket: 'examplebucket',
              prefix: 'test',
              accessKeyId: 'example',
              accessKeySecret: 'placeholder',
            )
            ..inBackground = true;
      p.preferences(minutes: 5, background: false);
      await t.pump(const Duration(minutes: 5));
      expect(calls, 0);
      p.preferences(background: true);
      await t.pump(const Duration(minutes: 5));
      expect(calls, 1);
      p.preferences(auto: false);
      await t.pump(const Duration(minutes: 5));
      expect(calls, 1);
      await p.sync();
      expect(calls, 2);
      p.dispose();
    },
  );
}
