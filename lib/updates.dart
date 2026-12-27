import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

const appVersion = '1.6.3';
const _repository = 'QianYuan1437/Dayloom';

enum ReleaseSource {
  github('GitHub', 'https://api.github.com/repos/$_repository/releases/latest'),
  cdn(
    'jsDelivr',
    'https://cdn.jsdelivr.net/gh/$_repository@main/docs/latest.json',
  ),
  pages('Dayloom 官网', 'https://qianyuan1437.github.io/Dayloom/latest.json');

  const ReleaseSource(this.label, this.url);
  final String label, url;
}

typedef ReleaseReader = Future<String> Function(ReleaseSource source);

/// Only stable numeric tags from this repository are actionable. Never run a
/// downloaded executable or follow an arbitrary link in release metadata.
bool newerVersion(String tag, {String current = appVersion}) {
  List<int> parse(String value) {
    if (!RegExp(r'^v?\d+\.\d+\.\d+$').hasMatch(value)) {
      throw const FormatException();
    }
    return value.replaceFirst('v', '').split('.').map(int.parse).toList();
  }

  final remote = parse(tag);
  final local = parse(current);
  for (var i = 0; i < 3; i++) {
    if (remote[i] != local[i]) return remote[i] > local[i];
  }
  return false;
}

Future<String> _readRelease(ReleaseSource source) async {
  final client = HttpClient()..userAgent = 'Dayloom/$appVersion';
  Future<String> request() async {
    final req = await client.getUrl(Uri.parse(source.url));
    req.followRedirects = false;
    final response = await req.close();
    if (response.statusCode != 200) throw const HttpException('Release');
    final limit = source == ReleaseSource.github ? 1024 * 1024 : 4096;
    var bytes = 0;
    return await response
        .map((part) {
          bytes += part.length;
          if (bytes > limit) throw const FormatException();
          return part;
        })
        .transform(utf8.decoder)
        .join();
  }

  try {
    return await request().timeout(
      Duration(seconds: source == ReleaseSource.github ? 3 : 4),
    );
  } finally {
    client.close(force: true);
  }
}

class ReleaseCheck extends ChangeNotifier {
  ReleaseCheck({this.fetch, this.reader = _readRelease});
  final Future<String> Function()? fetch;
  final ReleaseReader reader;
  ReleaseSource? source;
  String? checkedTag;

  Future<({String tag, ReleaseSource source})> _lookup(bool backupOnly) async {
    final custom = fetch;
    if (custom != null) {
      return (tag: await custom(), source: ReleaseSource.github);
    }
    ({String tag, ReleaseSource source})? best;
    for (final endpoint in ReleaseSource.values) {
      if (_disposed) break;
      if (backupOnly && endpoint == ReleaseSource.github) continue;
      try {
        final data = jsonDecode(await reader(endpoint));
        if (data is! Map ||
            data['draft'] != false ||
            data['prerelease'] != false ||
            (endpoint != ReleaseSource.github &&
                data['repository'] != _repository)) {
          continue;
        }
        final tag = data['tag_name'];
        if (tag is! String ||
            !RegExp(r'^v[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$').hasMatch(tag)) {
          continue;
        }
        final candidate = (tag: tag, source: endpoint);
        if (endpoint == ReleaseSource.github || newerVersion(tag)) {
          return candidate;
        }
        // Another mirror may already have caught up with a recent release.
        if (best == null || newerVersion(tag, current: best.tag)) {
          best = candidate;
        }
        if (!newerVersion(appVersion, current: tag)) break;
      } on Exception {
        // Each endpoint has its own request deadline. Never follow response URLs.
        continue;
      }
    }
    if (best != null) return best;
    throw const HttpException('Release unavailable');
  }

  bool busy = false;
  String? available;
  String? error;
  DateTime? lastCheck;
  Timer? _timer;
  bool _disposed = false;

  void automatic(bool enabled) {
    _timer?.cancel();
    if (!enabled) return;
    _timer = Timer.periodic(const Duration(days: 1), (_) => check());
    unawaited(check());
  }

  Future<void> check({bool backupOnly = false}) async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final result = await _lookup(backupOnly);
      if (_disposed) return;
      final tag = result.tag;
      source = result.source;
      checkedTag = tag;
      available = newerVersion(tag) ? tag : null;
      lastCheck = DateTime.now();
    } catch (_) {
      error = backupOnly ? '暂时无法连接备用更新源，请稍后重试。' : '暂时无法获取版本信息，请检查网络后重试。';
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> open() async {
    final url = Uri.https('github.com', '/$_repository/releases/latest');
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The desktop may have no default web browser.
    }
    error = '无法打开浏览器，请访问 $url';
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
