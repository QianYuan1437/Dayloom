import 'dart:convert';

import 'package:dayloom/oss.dart';
import 'package:flutter_test/flutter_test.dart';

const config = OssConfig(
  region: 'cn-hangzhou',
  bucket: 'examplebucket',
  accessKeyId: 'test-id',
  accessKeySecret: 'test-secret',
  prefix: 'dayloom/测试',
);
const folder = 'dayloom/测试/v1/devices/';
const a = {'id': 'a', 'modified': 1, 'deleted': false};
const b = {'id': 'b', 'modified': 1, 'deleted': false};
const removed = {'id': 'a', 'modified': 2, 'deleted': true};

String listing(Iterable<String> keys, {String? token}) =>
    '<ListBucketResult><IsTruncated>${token != null}</IsTruncated>'
    '${keys.map((k) => '<Contents><Key>$k</Key></Contents>').join()}'
    '${token == null ? '' : '<NextContinuationToken>$token</NextContinuationToken>'}'
    '</ListBucketResult>';

class FakeBucket {
  final objects = <String, String>{};
  final signatures = <String>[];
  final uploads = <String>[];
  Future<String> send(
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int>? body,
  ) async {
    signatures.add(headers['authorization']!.split('Signature=').last);
    final key = uri.pathSegments.join('/');
    if (uri.hasQuery) {
      if (uri.queryParameters['prefix'] != folder) throw StateError('prefix');
      return listing(objects.keys);
    }
    if (method == 'PUT') {
      objects[key] = utf8.decode(body!);
      uploads.add(key);
      return '';
    }
    return objects[key]!;
  }

  OssClient client() => OssClient(
    config,
    transport: send,
    clock: () => DateTime.utc(2025, 4, 11, 6, 41, 24),
  );
}

void main() {
  test('validates bucket, region and prefix before contacting OSS', () async {
    expect(config.validate(), isNull);
    for (final prefix in ['../home', 'a/b/./c', '/', 'a?b', 'a//b']) {
      final invalid = OssConfig(
        region: config.region,
        bucket: config.bucket,
        accessKeyId: config.accessKeyId,
        accessKeySecret: config.accessKeySecret,
        prefix: prefix,
      );
      expect(invalid.validate(), isNotNull);
    }
    final fake = FakeBucket();
    await expectLater(
      fake.client().sync('../other', [a]),
      throwsA(isA<OssException>()),
    );
    expect(fake.signatures, isEmpty);
  });

  test(
    'matches OSS Python SDK v2 1.4.2 V4 signatures for list, PUT and GET',
    () async {
      final fake = FakeBucket();
      final client = fake.client();
      await client.sync('pc', [a]);
      expect(await client.sync('pc', []), [a]);
      const list =
          'faffa6cac2affc3bc474fdb1e5d86aad41424d7935e87ad931abccce49df27e2';
      expect(fake.signatures, [
        list,
        '63fce11d2da5ec06f006d0c49bfea3b1bf9ecffa4a38e5427f407046ea3a9a89',
        list,
        '5dcef6a5288f42f41b00dbe50335bf4747e4b24d96374b5b1cf6cd81b5af2ce5',
      ]);
      expect(fake.uploads, ['${folder}pc.json']);
      expect(
        fake.objects.values.single,
        isNot(contains(config.accessKeySecret)),
      );
    },
  );

  test(
    'concurrent devices converge, preserve deletes, and skip unchanged PUTs',
    () async {
      final fake = FakeBucket();
      final pc = fake.client(), phone = fake.client();
      await Future.wait([
        pc.sync('pc', [a]),
        phone.sync('phone', [b]),
      ]);
      expect(
        fake.objects.keys,
        unorderedEquals(['${folder}pc.json', '${folder}phone.json']),
      );
      expect(await pc.sync('pc', [a]), [a, b]);
      expect(await phone.sync('phone', [removed, b]), [removed, b]);
      expect(await pc.sync('pc', [a, b]), [removed, b]);
      final count = fake.uploads.length;
      await phone.sync('phone', [removed, b]);
      expect(fake.uploads, hasLength(count));
    },
  );

  test('same microsecond ties prefer deletion then stable JSON order', () {
    const left = {...a, 'title': 'z'};
    const right = {'title': 'a', ...a};
    const tombstone = {'id': 'a', 'modified': 1, 'deleted': true};
    expect(mergeRecords([left, right]), [left]);
    expect(mergeRecords([right, left]), [left]);
    expect(mergeRecords([tombstone, left]), [tombstone]);
    expect(mergeRecords([left, tombstone]), [tombstone]);
  });

  test(
    'paginates and ignores keys belonging to unrelated applications',
    () async {
      final fake = FakeBucket();
      await fake.client().sync('phone', [b]);
      final calls = <Uri>[];
      final client = OssClient(
        config,
        transport: (method, uri, headers, body) async {
          calls.add(uri);
          if (!uri.hasQuery) return fake.send(method, uri, headers, body);
          if (uri.queryParameters.containsKey('continuation-token')) {
            return listing(fake.objects.keys);
          }
          return listing([
            'other/file.json',
            '${folder}more/i.json',
            '${folder}readme.md',
          ], token: 'a+b/c=');
        },
      );
      expect(await client.sync('pc', [a]), [a, b]);
      expect(calls[1].query, contains('continuation-token=a%2Bb%2Fc%3D'));
      expect(calls, hasLength(4));
    },
  );

  test(
    'malformed snapshots never propagate to the local device snapshot',
    () async {
      final fake = FakeBucket();
      for (final invalid in [
        'private malformed text',
        '{"version":2,"records":[]}',
        '{"version":1,"records":[{}]}',
        '{"version":1,"records":[4]}',
      ]) {
        fake.objects['${folder}bad.json'] = invalid;
        await expectLater(
          fake.client().sync('pc', [a]),
          throwsA(
            isA<OssException>().having(
              (e) => e.message,
              'message',
              isNot(contains('private')),
            ),
          ),
        );
        expect(fake.uploads, isEmpty);
      }
    },
  );

  test(
    'cannot write after broken pagination or incomplete remote validation',
    () async {
      final fake = FakeBucket();
      await fake.client().sync('phone', [b]);
      for (final client in [
        OssClient(
          config,
          transport: (m, u, h, b) async => listing([], token: 'loop'),
        ),
        OssClient(
          config,
          transport: fake.send,
          validateRecord: (_) => throw FormatException(),
        ),
      ]) {
        await expectLater(client.sync('pc', [a]), throwsA(isA<OssException>()));
        expect(fake.uploads, ['${folder}phone.json']);
      }
    },
  );
}
