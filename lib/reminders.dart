import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'entry.dart';

const snoozeOptions = {5: '5 分钟', 10: '10 分钟', 15: '15 分钟', 30: '30 分钟'};

typedef _Snooze = ({DateTime original, DateTime until, String body});

String _body(Entry entry) {
  final time = entry.allDay
      ? '全天'
      : '${clock(entry.start)} – ${clock(entry.end)}';
  return '${dateLabel(entry.day)} · $time';
}

typedef _Notice = ({DateTime at, String title, String body, bool ring});

extension on _Notice {
  Map<String, Object> payload(String id, int snooze, [DateTime? delivery]) => {
    'id': id,
    'title': title,
    'body': body,
    'at': (delivery ?? at).toIso8601String(),
    'snooze': snooze,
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
  bool notifications = true, exact = true, fullScreen = false;
  String ringtone = '系统默认铃声';
  bool customRingtone = false;
  int snoozeMinutes = 10;
  int? _lastMinutes;
  VoidCallback? saveSnooze;
  final _snoozed = <String, _Snooze>{};
  String? error;
  bool _started = false, _disposed = false;
  Future<void> _pending = Future.value();
  Future<void> get pending => _pending;
  List<Entry>? _last;
  final _waiting = <String, _Notice>{};
  final _shown = <String, ({_Notice notice, DateTime at, int minutes})>{};
  Timer? _timer;
  Duration? _offset;

  void start(List<Entry> entries) {
    if (_started) return;
    _started = true;
    channel.setMethodCallHandler((call) async {
      if (android && call.method == 'open') {
        openId.value = call.arguments as String;
      } else if (!android && call.method == 'snooze') {
        final data = call.arguments as Map;
        _snooze(data['id'] as String, data['at'] as String);
      } else {
        throw MissingPluginException();
      }
    });
    refresh(entries);
  }

  // Desktop snoozes belong to this computer. Keep the original local alarm
  // time for matching future syncs and the elapsed-time deadline in UTC.
  void restoreSnoozes(Object? saved) {
    if (android || saved is! Map) return;
    for (final item in saved.entries) {
      final value = item.value;
      if (item.key is! String || value is! Map || value['body'] is! String) {
        continue;
      }
      final original = DateTime.tryParse('${value['original']}');
      final until = DateTime.tryParse('${value['until']}');
      if (original == null || until == null || !until.isAfter(_now())) continue;
      _snoozed[item.key as String] = (
        original: original,
        until: until.toLocal(),
        body: value['body'] as String,
      );
    }
  }

  Map<String, Object> localSnoozes(List<Entry> entries) {
    if (_snoozed.isEmpty) return {};
    final result = <String, Object>{};
    for (final entry in entries) {
      final delay = _snoozed[entry.id];
      if (delay != null &&
          entry.alert == AlertMode.alarm &&
          entry.alertAt == delay.original &&
          _body(entry) == delay.body) {
        result[entry.id] = {
          'original': delay.original.toIso8601String(),
          'until': delay.until.toUtc().toIso8601String(),
          'body': delay.body,
        };
      }
    }
    return result;
  }

  void _snooze(String id, String at) {
    final active = _shown[id];
    if (active == null ||
        !active.notice.ring ||
        active.at.toIso8601String() != at) {
      return;
    }
    _shown.remove(id);
    final until = _now().add(Duration(minutes: active.minutes));
    _snoozed[id] = (
      original: active.notice.at,
      until: until,
      body: active.notice.body,
    );
    _waiting[id] = active.notice;
    _tick();
    saveSnooze?.call();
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
      fullScreen = response?['fullScreen'] as bool? ?? fullScreen;
      ringtone = response?['ringtone'] as String? ?? ringtone;
      customRingtone = response?['customRingtone'] as bool? ?? customRingtone;
      error = null;
    } catch (_) {
      if (_disposed) return;
      error = method == 'pickRingtone' || method == 'resetRingtone'
          ? '无法使用这个铃声，请重新选择。'
          : '系统提醒暂时不可用，请检查通知设置后重试。';
    }
    notifyListeners();
  }

  Future<void> request() async {
    if (!_started || !android) return;
    await pending;
    if (!_disposed && !notifications) await _call('request');
  }

  Future<void> pickRingtone() => _call('pickRingtone');
  Future<void> resetRingtone() => _call('resetRingtone');

  Future<void> settings([String target = 'notifications']) =>
      _call('settings', android ? target : null);

  void refresh(List<Entry> entries) {
    if (!_started || _disposed) return;
    if (!android) unawaited(_call('status'));
    update(entries, force: true);
  }

  void update(List<Entry> entries, {bool force = false}) {
    if (!_started ||
        _disposed ||
        (!force &&
            identical(entries, _last) &&
            _lastMinutes == snoozeMinutes)) {
      return;
    }
    _last = entries;
    _lastMinutes = snoozeMinutes;
    final next = <String, _Notice>{};
    for (final e in entries) {
      final at = e.alertAt;
      if (at == null) continue;
      next[e.id] = (
        at: at,
        title: e.title,
        body: _body(e),
        ring: e.alert == AlertMode.alarm,
      );
    }
    if (android) {
      // Serialize replacements, including those from a headless sync job.
      final list = [
        for (final e in next.entries) e.value.payload(e.key, snoozeMinutes),
      ];
      _pending = _pending.then((_) async {
        if (!_disposed) await _call('replace', list);
      });
      return;
    }

    final now = _now();
    _offset = now.timeZoneOffset;
    for (final id in _shown.keys.toList()) {
      if (_shown[id]!.notice != next[id]) {
        _shown.remove(id);
        unawaited(_call('cancel', id));
      }
    }
    _snoozed.removeWhere(
      (id, delay) =>
          next[id]?.at != delay.original ||
          next[id]?.ring != true ||
          next[id]?.body != delay.body,
    );
    _waiting.removeWhere(
      (id, old) =>
          next[id]?.at != old.at ||
          next[id]?.ring != old.ring ||
          next[id]?.body != old.body,
    );
    for (final item in next.entries) {
      final id = item.key;
      if (_snoozed.containsKey(id) ||
          _waiting.containsKey(id) ||
          item.value.at.isAfter(now)) {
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
      final delivery = _snoozed[id]?.until ?? notice.at;
      final remaining = delivery.difference(now);
      if (remaining > Duration.zero) {
        if (remaining < delay) delay = remaining;
        continue;
      }
      _waiting.remove(id);
      _snoozed.remove(id);
      if (remaining < const Duration(hours: -1)) continue;
      _shown[id] = (notice: notice, at: delivery, minutes: snoozeMinutes);
      final payload = notice.payload(id, snoozeMinutes, delivery);
      if (remaining < const Duration(minutes: -5)) payload['ring'] = false;
      unawaited(_call('show', payload));
    }
    if (_waiting.isNotEmpty) _timer = Timer(delay, _tick);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_started) channel.setMethodCallHandler(null);
    openId.dispose();
    super.dispose();
  }
}
