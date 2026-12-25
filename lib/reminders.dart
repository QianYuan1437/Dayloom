import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'entry.dart';

typedef _Notice = ({DateTime at, String title, String body, bool ring});

extension on _Notice {
  Map<String, Object> payload(String id) => {
    'id': id,
    'title': title,
    'body': body,
    'at': at.toIso8601String(),
    'ring': ring,
  };
}

/// Android owns the schedule across process restarts. On desktops one timer
/// drives all reminders while Dayloom runs, even with the window in the tray.
class Reminders extends ChangeNotifier {
  Reminders({bool? android, DateTime Function()? now})
    : android = android ?? Platform.isAndroid,
      _now = now ?? DateTime.now;
  static const channel = MethodChannel('dayloom/reminders');
  final DateTime Function() _now;
  final bool android;
  final openId = ValueNotifier<String?>(null);
  bool notifications = true, exact = true;
  String? error;
  bool _started = false, _disposed = false;
  Future<void> _pending = Future.value();
  Future<void> get pending => _pending;
  List<Entry>? _last;
  final _waiting = <String, _Notice>{};
  final _shown = <String, _Notice>{};
  Timer? _timer;
  Duration? _offset;

  void start(List<Entry> entries) {
    if (_started) return;
    _started = true;
    if (android) {
      channel.setMethodCallHandler((call) async {
        if (call.method != 'open') throw MissingPluginException();
        openId.value = call.arguments as String;
      });
    }
    refresh(entries);
  }

  Future<void> _call(String method, [Object? argument]) async {
    try {
      final response = await channel.invokeMapMethod<String, dynamic>(
        method,
        argument,
      );
      if (_disposed) return;
      notifications = response?['notifications'] as bool? ?? notifications;
      exact = response?['exact'] as bool? ?? exact;
      error = null;
    } catch (_) {
      if (_disposed) return;
      error = '系统提醒暂时不可用，请检查通知设置后重试。';
    }
    notifyListeners();
  }

  Future<void> request() async {
    if (!_started || !android) return;
    await pending;
    if (!_disposed && !notifications) await _call('request');
  }

  Future<void> settings([String target = 'notifications']) =>
      _call('settings', android ? target : null);

  void refresh(List<Entry> entries) {
    if (!_started || _disposed) return;
    if (!android) unawaited(_call('status'));
    update(entries, force: true);
  }

  void update(List<Entry> entries, {bool force = false}) {
    if (!_started || _disposed || (!force && identical(entries, _last))) return;
    _last = entries;
    final next = <String, _Notice>{};
    for (final e in entries) {
      final at = e.alertAt;
      if (at == null) continue;
      final time = e.allDay ? '全天' : '${clock(e.start)} – ${clock(e.end)}';
      next[e.id] = (
        at: at,
        title: e.title,
        body: '${dateLabel(e.day)} · $time',
        ring: e.alert == AlertMode.alarm,
      );
    }
    if (android) {
      // Serialize replacements, including those from a headless sync job.
      final list = [for (final e in next.entries) e.value.payload(e.key)];
      _pending = _pending.then((_) async {
        if (!_disposed) await _call('replace', list);
      });
      return;
    }

    final now = _now();
    _offset = now.timeZoneOffset;
    for (final id in _shown.keys.toList()) {
      if (_shown[id] != next[id]) {
        _shown.remove(id);
        unawaited(_call('cancel', id));
      }
    }
    _waiting.removeWhere((id, old) => next[id]?.at != old.at);
    for (final item in next.entries) {
      final id = item.key;
      if (_waiting.containsKey(id) || item.value.at.isAfter(now)) {
        _waiting[id] = item.value;
      }
    }
    _tick();
  }

  void _tick() {
    _timer?.cancel();
    if (_disposed) return;
    final now = _now();
    if (_offset != now.timeZoneOffset) {
      update(_last!, force: true);
      return;
    }
    // Re-check wall time periodically to handle sleep and clock adjustments.
    var delay = const Duration(minutes: 1);
    for (final id in _waiting.keys.toList()) {
      final notice = _waiting[id]!;
      final remaining = notice.at.difference(now);
      if (remaining > Duration.zero) {
        if (remaining < delay) delay = remaining;
        continue;
      }
      _waiting.remove(id);
      if (remaining < const Duration(hours: -1)) continue;
      _shown[id] = notice;
      final payload = notice.payload(id);
      if (remaining < const Duration(minutes: -5)) payload['ring'] = false;
      unawaited(_call('show', payload));
    }
    if (_waiting.isNotEmpty) _timer = Timer(delay, _tick);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_started && android) channel.setMethodCallHandler(null);
    openId.dispose();
    super.dispose();
  }
}
