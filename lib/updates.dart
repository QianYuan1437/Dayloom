import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

const appVersion = '1.6.1';
const _repository = 'QianYuan1437/Dayloom';
const _latest = 'https://api.github.com/repos/$_repository/releases/latest';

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

Future<String> fetchLatestTag() async {
  final client = HttpClient()..userAgent = 'Dayloom/$appVersion';
  Future<String> request() async {
    final req = await client.getUrl(Uri.parse(_latest));
    req.followRedirects = false;
    final response = await req.close();
    if (response.statusCode != 200) throw const HttpException('Release');
    var bytes = 0;
    final body = await response
        .map((part) {
          bytes += part.length;
          if (bytes > 1024 * 1024) throw const FormatException();
          return part;
        })
        .transform(utf8.decoder)
        .join();
    final data = jsonDecode(body);
    if (data['draft'] != false || data['prerelease'] != false) {
      throw const FormatException();
    }
    return data['tag_name'] as String;
  }

  try {
    return await request().timeout(const Duration(seconds: 15));
  } finally {
    client.close(force: true);
  }
}

class ReleaseCheck extends ChangeNotifier {
  ReleaseCheck({this.fetch = fetchLatestTag});
  final Future<String> Function() fetch;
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

  Future<void> check() async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final tag = await fetch();
      available = newerVersion(tag) ? tag : null;
      lastCheck = DateTime.now();
    } catch (_) {
      error = '暂时无法连接 GitHub，请稍后重试。';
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
