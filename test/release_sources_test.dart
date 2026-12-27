import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dayloom/updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String manifest(
    String version, {
    String repo = 'QianYuan1437/Dayloom',
    bool draft = false,
    bool pre = false,
  }) => jsonEncode({
    'repository': repo,
    'tag_name': version,
    'draft': draft,
    'prerelease': pre,
  });

  test('GitHub succeeds without contacting backup hosts', () async {
    final calls = <ReleaseSource>[];
    final check = ReleaseCheck(
      reader: (source) async {
        calls.add(source);
        return manifest('v$appVersion');
      },
    );
    await check.check();
    expect(calls, [ReleaseSource.github]);
    expect(check.source, ReleaseSource.github);
    expect(check.available, isNull);
    check.dispose();
  });
  test(
    'blocked or timed out GitHub is retried using the public manifest',
    () async {
      for (final error in [
        const SocketException('blocked'),
        TimeoutException('slow'),
        const HttpException('rate limited'),
      ]) {
        final check = ReleaseCheck(
          reader: (source) async {
            if (source == ReleaseSource.github) throw error;
            return manifest('v20.0.0');
          },
        );
        await check.check();
        expect(check.error, isNull);
        expect(check.source, ReleaseSource.cdn);
        expect(check.available, 'v20.0.0');
        check.dispose();
      }
    },
  );
  test('manual backup bypasses GitHub and handles a stale CDN entry', () async {
    final calls = <ReleaseSource>[];
    final check = ReleaseCheck(
      reader: (source) async {
        calls.add(source);
        return manifest(source == ReleaseSource.cdn ? 'v1.0.1' : 'v20.0.1');
      },
    );
    await check.check(backupOnly: true);
    expect(calls, [ReleaseSource.cdn, ReleaseSource.pages]);
    expect(check.source, ReleaseSource.pages);
    expect(check.available, 'v20.0.1');
    check.dispose();
  });
  test(
    'only stable numeric tags for our repository are accepted from backups',
    () async {
      for (final bad in [
        '<html>error</html>',
        '[]',
        manifest('v20.0.0', repo: 'another/repo'),
        manifest('v20.0.0', draft: true),
        manifest('v20.0.0', pre: true),
        manifest('v20.0.0-beta'),
        manifest('https://example.com'),
      ]) {
        final check = ReleaseCheck(reader: (_) async => bad);
        await check.check(backupOnly: true);
        expect(check.error, isNotNull);
        expect(check.lastCheck, isNull);
        expect(check.available, isNull);
        check.dispose();
      }
    },
  );
  test(
    'a failed secondary source keeps the available numeric fallback',
    () async {
      final check = ReleaseCheck(
        reader: (source) async {
          if (source == ReleaseSource.cdn) return manifest('v1.0.0');
          throw const SocketException('offline');
        },
      );
      await check.check();
      expect(check.error, isNull);
      expect(check.source, ReleaseSource.cdn);
      expect(check.checkedTag, 'v1.0.0');
      check.dispose();
    },
  );
}
