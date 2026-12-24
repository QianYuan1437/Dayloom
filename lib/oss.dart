import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

class OssConfig {
  const OssConfig({
    required this.region,
    required this.bucket,
    required this.accessKeyId,
    required this.accessKeySecret,
    required this.prefix,
  });

  final String region, bucket, accessKeyId, accessKeySecret, prefix;

  String get _region => region.replaceFirst(RegExp(r'^oss-'), '');
  String get _folder => prefix.replaceAll(RegExp(r'^/+|/+$'), '');

  String? validate() {
    if (!RegExp(r'^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$').hasMatch(bucket)) {
      return '请输入有效的 Bucket 名称';
    }
    if (!RegExp(r'^[a-z]{2,8}(-[a-z0-9]+)+$').hasMatch(_region) ||
        _region.length > 58 ||
        _region.endsWith('-internal')) {
      return '请填写地域 ID，例如 cn-hangzhou';
    }
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(accessKeyId) ||
        accessKeySecret.isEmpty ||
        RegExp(r'\s').hasMatch(accessKeySecret)) {
      return '请检查 AccessKey ID 和 Secret，不能留空或包含空格';
    }
    if (utf8.encode(_folder).length > 850 ||
        _folder
            .split('/')
            .any(
              (s) =>
                  s.isEmpty ||
                  s == '.' ||
                  s == '..' ||
                  !RegExp(r'^[a-zA-Z0-9_.\-\u3400-\u9fff]+$').hasMatch(s),
            )) {
      return '同步目录可用中英文、数字、短横线、下划线与点，例如 dayloom/home';
    }
    return null;
  }
}

class OssException implements Exception {
  const OssException(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef OssRecord = Map<String, dynamic>;

Object? _sorted(Object? value) => switch (value) {
  OssRecord map => SplayTreeMap<String, dynamic>.from(
    map.map((k, v) => MapEntry(k, _sorted(v))),
  ),
  List list => list.map(_sorted).toList(),
  _ => value,
};

int _compare(OssRecord a, OssRecord b) {
  final byTime = (a['modified'] as int).compareTo(b['modified']);
  if (byTime != 0) return byTime;
  if (a['deleted'] != b['deleted']) return a['deleted'] ? 1 : -1;
  // Same clock tick on two devices. Tie breaking must be symmetric even if
  // their JSON serializers emit fields in different orders.
  if (jsonEncode(a) == jsonEncode(b)) return 0;
  return jsonEncode(_sorted(a)).compareTo(jsonEncode(_sorted(b)));
}

/// Merge by stable ID and retain tombstones so offline devices cannot revive
/// events removed elsewhere. Output order is independent of device order.
List<OssRecord> mergeRecords(Iterable<OssRecord> records) {
  final latest = SplayTreeMap<String, OssRecord>();
  for (final row in records) {
    final id = row['id'];
    if (id is! String ||
        id.isEmpty ||
        row['modified'] is! int ||
        row['deleted'] is! bool) {
      throw const OssException('日程缺少标识、修改时间或删除标记，同步已中止');
    }
    final old = latest[id];
    if (old == null || _compare(row, old) > 0) latest[id] = row;
  }
  return latest.values.toList();
}

typedef OssTransport =
    Future<String> Function(
      String method,
      Uri uri,
      Map<String, String> headers,
      List<int>? body,
    );

const _maxBytes = 16 * 1024 * 1024;
const _tooLarge = OssException('单份同步数据超过 16 MB，同步已中止');
const _malformed = OssException('云端数据损坏或版本不兼容，未上传更改');
final _devicePattern = RegExp(r'^[a-zA-Z0-9_-]{1,128}$');

class OssClient {
  OssClient(
    this.config, {
    this.validateRecord,
    OssTransport? transport,
    DateTime Function()? clock,
  }) : _transport = transport,
       _clock = clock ?? DateTime.now;

  final OssConfig config;
  final void Function(OssRecord)? validateRecord;
  final OssTransport? _transport;
  final DateTime Function() _clock;

  // See https://www.alibabacloud.com/help/en/oss/developer-reference/recommend-to-use-signature-version-4
  Map<String, String> _headers(String method, Uri uri, List<int>? body) {
    final now = _clock().toUtc();
    final time = now
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(RegExp('[-:]'), '');
    final stamp = '${time}Z';
    final date = stamp.substring(0, 8);
    final scope = '$date/${config._region}/oss/aliyun_v4_request';
    const algorithm = 'OSS4-HMAC-SHA256';
    const payload = 'UNSIGNED-PAYLOAD';
    final signed = <String, String>{
      if (body != null) 'content-md5': base64.encode(md5.convert(body).bytes),
      if (body != null) 'content-type': 'application/json',
      'x-oss-content-sha256': payload,
      'x-oss-date': stamp,
    };
    final headers = signed.entries.map((e) => '${e.key}:${e.value}\n').join();
    final canonical = [
      method,
      '/${config.bucket}${uri.path}',
      uri.query,
      headers,
      '',
      payload,
    ].join('\n');
    final toSign =
        '$algorithm\n$stamp\n$scope\n${sha256.convert(utf8.encode(canonical))}';
    List<int> key = utf8.encode('aliyun_v4${config.accessKeySecret}');
    for (final part in scope.split('/')) {
      key = Hmac(sha256, key).convert(utf8.encode(part)).bytes;
    }
    final signature = Hmac(sha256, key).convert(utf8.encode(toSign));
    return {
      ...signed,
      'date': HttpDate.format(now),
      'authorization':
          '$algorithm Credential=${config.accessKeyId}/$scope,Signature=$signature',
    };
  }

  Future<String> _request(
    OssTransport send,
    String key, {
    Map<String, String>? query,
    List<int>? body,
  }) {
    final method = body == null ? 'GET' : 'PUT';
    final host = '${config.bucket}.oss-${config._region}.aliyuncs.com';
    // Query keys here are ASCII literals. Encode values separately to keep
    // slashes in prefix and plus signs in continuation tokens unambiguous.
    final uri = Uri(
      scheme: 'https',
      host: host,
      path: '/$key',
      query: query == null
          ? null
          : (query.keys.toList()..sort())
                .map(
                  (k) =>
                      '$k=${Uri.encodeQueryComponent(query[k]!).replaceAll('+', '%20')}',
                )
                .join('&'),
    );
    return send(
      method,
      uri,
      _headers(method, uri, body),
      body,
    ).timeout(const Duration(seconds: 30));
  }

  Future<String> _send(
    HttpClient client,
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int>? body,
  ) async {
    final req = await client.openUrl(method, uri);
    req.followRedirects = false;
    headers.forEach(req.headers.set);
    if (body != null) {
      req.contentLength = body.length;
      req.add(body);
    }
    final response = await req.close();
    if (response.statusCode != HttpStatus.ok) {
      throw OssException(switch (response.statusCode) {
        403 => 'OSS 拒绝访问，请检查密钥、读写及列举权限和设备时间',
        404 => '未找到 Bucket 或快照，请核对地域和桶名后重试',
        301 || 307 => 'OSS 地域不匹配，请检查地域 ID',
        final code => 'OSS 请求失败（HTTP $code），请稍后重试',
      });
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (chunk.length + bytes.length > _maxBytes) throw _tooLarge;
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes());
  }

  Stream<String> _keys(OssTransport send, String folder) async* {
    String? token;
    final seen = <String>{};
    while (true) {
      final page = await _request(
        send,
        '',
        query: {
          'list-type': '2',
          'prefix': folder,
          'continuation-token': ?token,
        },
      );
      final root = XmlDocument.parse(page).rootElement;
      if (root.name.local != 'ListBucketResult') throw _malformed;
      for (final obj in root.findElements('Contents')) {
        final key = obj.getElement('Key')?.innerText;
        if (key == null) throw _malformed;
        if (key.startsWith(folder) &&
            key.endsWith('.json') &&
            _devicePattern.hasMatch(
              key.substring(folder.length, key.length - 5),
            )) {
          yield key;
        }
      }
      final more = root.getElement('IsTruncated')?.innerText;
      if (more == 'false') return;
      token = root.getElement('NextContinuationToken')?.innerText;
      if (more != 'true' ||
          token == null ||
          token.isEmpty ||
          !seen.add(token)) {
        throw _malformed;
      }
    }
  }

  /// Read every device before updating only this installation's snapshot.
  /// Concurrent writes by other devices are picked up on the next sync.
  Future<List<OssRecord>> sync(String deviceId, List<OssRecord> local) async {
    final error = config.validate();
    if (error != null) throw OssException(error);
    if (!_devicePattern.hasMatch(deviceId)) {
      throw const OssException('设备标识无效');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    final send = _transport ?? (m, u, h, b) => _send(client, m, u, h, b);
    final folder = '${config._folder}/v1/devices/';
    final own = '$folder$deviceId.json';
    String? previous;
    try {
      var merged = mergeRecords(local);
      await for (final key in _keys(send, folder)) {
        final raw = await _request(send, key);
        final data = jsonDecode(raw);
        if (data is! OssRecord ||
            data['version'] != 1 ||
            data['records'] is! List) {
          throw _malformed;
        }
        final remote = (data['records'] as List).cast<OssRecord>();
        if (validateRecord != null) remote.forEach(validateRecord!);
        merged = mergeRecords(merged.followedBy(remote));
        if (key == own) previous = raw;
      }
      final json = jsonEncode({'version': 1, 'records': merged});
      if (previous != json && merged.isNotEmpty) {
        final bytes = utf8.encode(json);
        if (bytes.length > _maxBytes) throw _tooLarge;
        await _request(send, own, body: bytes);
      }
      return merged;
    } on OssException {
      rethrow;
    } on TimeoutException {
      throw const OssException('连接 OSS 超时，请稍后重试');
    } on IOException {
      throw const OssException('无法连接 OSS，请检查网络、地域和系统时间');
    } catch (_) {
      // Never surface response bodies, credentials or calendar text.
      throw _malformed;
    } finally {
      client.close(force: true);
    }
  }
}
