part of 'reminders.dart';

/// Test deliveries never enter the planner, its snooze journal or OSS.
/// Android owns its wake-up even if the activity or process goes away.
class AlarmPreview extends ChangeNotifier {
  AlarmPreview._(this._service);
  final Reminders _service;
  Timer? _timer;
  int _until = 0;
  int _minutes = 10;
  int _generation = 0;
  String? _id, _at;
  bool busy = false;

  bool get active => _until != 0;
  bool get ringing => _until == -1;
  int get remaining => _until <= 0
      ? 0
      : max(
          0,
          ((_until - _service._now().millisecondsSinceEpoch) / 1000).ceil(),
        );

  Future<void> start({bool delayed = false}) async {
    if (busy || active || !_service._started || _service._disposed) return;
    final generation = ++_generation;
    busy = true;
    notifyListeners();
    try {
      if (_service.android) {
        await _service.request();
      }
      if (_service._disposed || generation != _generation) return;
      await _service._call('status');
      if (_service._disposed ||
          generation != _generation ||
          !_service.notifications ||
          _service.error != null ||
          active) {
        return;
      }
      _minutes = _service.snoozeMinutes;
      if (_service.android) {
        await _service._call('testAlarm', {
          'seconds': delayed ? 10 : 0,
          'snooze': _minutes,
        });
      } else if (delayed) {
        _wait(const Duration(seconds: 10));
      } else {
        await _show();
      }
    } finally {
      if (!_service._disposed && generation == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> cancel() async {
    if (_service._disposed || (!active && !busy)) return;
    ++_generation;
    busy = false;
    final id = _id;
    _set(0);
    if (_service.android) {
      await _service._call('cancelTest');
    } else if (id != null) {
      await _service._call('cancel', id);
    }
  }

  void _wait(Duration delay) {
    _set(_service._now().add(delay).millisecondsSinceEpoch);
  }

  void _set(int value) {
    if (value == _until || _service._disposed) return;
    _timer?.cancel();
    _until = value;
    if (!ringing) _id = _at = null;
    if (ringing) {
      _timer = Timer(const Duration(seconds: 60), () {
        if (_service.android) {
          unawaited(_service._call('status'));
        } else {
          unawaited(cancel());
        }
      });
    } else if (active) {
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (remaining > 0) {
          notifyListeners();
        } else if (_service.android) {
          // An inexact alarm may arrive late. Never simulate that it fired.
          if (timer.tick % 5 == 0) unawaited(_service._call('status'));
        } else if (_service._now().millisecondsSinceEpoch - _until > 60000) {
          _set(0); // Don't surprise someone returning from sleep.
        } else {
          unawaited(_show());
        }
      });
    }
    notifyListeners();
  }

  Future<void> _show() async {
    final id = 'test-${uniqueId()}';
    final at = _service._now();
    _id = id;
    _at = at.toIso8601String();
    _set(-1);
    final notice = (
      at: at,
      title: 'Dayloom · 测试闹钟',
      body: '可选择停止或稍后提醒',
      ring: true,
    );
    await _service._show(notice.payload(id, _minutes)..['test'] = true);
    if (id == _id && (!_service.notifications || _service.error != null)) {
      _set(0);
    }
  }

  bool _action(String method, String id, String at) {
    if (id != _id || at != _at) return false;
    if (method == 'snooze') {
      _wait(Duration(minutes: _minutes));
    } else if (method == 'stopped') {
      _set(0);
    }
    return true;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
