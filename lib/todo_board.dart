part of 'planner.dart';

/// Mirrors only the fields needed by the desktop and Android widgets.
/// The planner is still the only writer, including for headless Android taps.
class TodoBoard extends ChangeNotifier with WidgetsBindingObserver {
  TodoBoard({TargetPlatform? platform, DateTime Function()? now})
    : platform =
          platform ??
          (Platform.isAndroid
              ? TargetPlatform.android
              : Platform.isWindows
              ? TargetPlatform.windows
              : TargetPlatform.linux),
      _now = now ?? DateTime.now;

  static const channel = MethodChannel('dayloom/widget');
  final TargetPlatform platform;
  final DateTime Function() _now;
  bool get android => platform == TargetPlatform.android;
  bool get windows => platform == TargetPlatform.windows;
  bool get supported => android || windows;
  bool enabled = false, pinned = false, canRequestPin = true;
  int days = 7, opacity = 78;
  bool locked = false;
  // Zero selects theme colors. Custom colors are always opaque ARGB.
  int fontSize = 15, textColor = 0;
  String? error;
  final action = ValueNotifier<({String method, String? id})?>(null);
  Planner? _planner;
  Future<void> Function()? _show;
  Future<void> pending = Future.value();
  bool _disposed = false;
  Object? _last;
  int _revision = 0;
  String? _editedId;
  // Only compare against a snapshot acknowledged by the desktop window.
  Map<String, int>? _displayed;
  (DateTime, int)? _displayedRange;

  Map<String, Object> get settings => {
    if (windows) ...{
      'enabled': enabled,
      'locked': locked,
      'fontSize': fontSize,
      'textColor': textColor,
    },
    'days': days,
    'opacity': opacity,
  };

  void _restore(Object? saved) {
    if (!supported || saved is! Map) return;
    enabled = windows && saved['enabled'] == true;
    if (windows) {
      locked = saved['locked'] == true;
      final size = saved['fontSize'];
      final color = saved['textColor'];
      if (size is int) fontSize = size.clamp(12, 22);
      if (color is int && color >= 0xff000000 && color <= 0xffffffff) {
        textColor = color;
      }
    }
    days = saved['days'] == 1 ? 1 : 7;
    final value = saved['opacity'];
    if (value is int) opacity = value.clamp(0, 100);
  }

  void start(Planner planner, {Future<void> Function()? show}) {
    if (!supported || _planner != null || _disposed) return;
    _planner = planner;
    _show = show;
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler(_receive);
    update(force: true);
  }

  void configure({
    bool? pin,
    int? range,
    int? percent,
    bool? lock,
    int? size,
    int? color,
  }) {
    if (_disposed || _planner == null) return;
    if (windows && pin != null) enabled = pin;
    if (windows) {
      if (lock != null) locked = lock;
      if (size != null) fontSize = size.clamp(12, 22);
      if (color != null) textColor = color == 0 ? 0 : color | 0xff000000;
    }
    if (range != null) days = range == 1 ? 1 : 7;
    if (percent != null) opacity = percent.clamp(0, 100);
    _planner!._save();
  }

  Future<bool> requestPin() async {
    if (!android || !canRequestPin || _disposed) return false;
    await pending;
    if (_disposed) return false;
    final response = await _call('pin');
    return response?['requested'] == true;
  }

  Future<void> resetPosition() async {
    if (windows && enabled && !locked) await _call('resetPosition');
  }

  Future<Map<String, dynamic>?> _call(String method, [Object? args]) async {
    if (_disposed) return null;
    Map<String, dynamic>? result;
    try {
      final reply = channel.invokeMapMethod<String, dynamic>(method, args);
      result = windows
          ? await reply.timeout(const Duration(seconds: 2))
          : await reply;
      if (_disposed) return null;
      pinned = result?['pinned'] as bool? ?? pinned;
      canRequestPin = result?['supported'] as bool? ?? canRequestPin;
      error = windows && enabled && !pinned ? '未能固定到桌面，请重试。' : null;
    } on Exception {
      if (_disposed) return null;
      error = '桌面小组件暂时不可用，请重试。';
      _last = null;
    }
    notifyListeners();
    return result;
  }

  Future<bool> _receive(MethodCall call) async {
    final p = _planner;
    if (p == null || _disposed) return false;
    if (android && call.method == 'refresh') {
      update(force: true);
      await Future.wait([p.reminders.pending, pending]);
      return error == null && p.storageError == null;
    }
    if (windows && call.method == 'unpin') {
      configure(pin: false);
      return true;
    }
    if (windows && !enabled) return false;
    if (call.method == 'complete' || call.method == 'open') {
      final data = call.arguments;
      if (data is! Map || data['id'] is! String) return false;
      final entry = p._items[data['id']];
      if (entry == null || entry.deleted || entry.done) {
        update(force: true);
        await pending;
        return false;
      }
      if (call.method == 'complete') {
        // A queued click must not complete a changed or rescheduled entry.
        final today = dateOnly(_now());
        if (entry.modified != data['modified'] ||
            entry.day.isBefore(today) ||
            !entry.day.isBefore(addDays(today, days))) {
          update(force: true);
          await pending;
          return false;
        }
        p.put([entry.change(done: true)]);
        await Future.wait([p.reminders.pending, pending]);
        return p.storageError == null;
      }
      action.value = (method: 'open', id: entry.id);
    } else if (call.method == 'today' || call.method == 'add') {
      action.value = (method: call.method, id: null);
    } else {
      throw MissingPluginException();
    }
    await _show?.call();
    return true;
  }

  @override
  void didChangePlatformBrightness() => update();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        (windows && enabled && state == AppLifecycleState.hidden)) {
      update(force: android || enabled);
    }
  }

  void update({bool force = false, String? editedId}) {
    final p = _planner;
    if (_disposed || p == null || p.storageError != null) return;
    final today = dateOnly(_now());
    final dark =
        p.mode == ThemeMode.dark ||
        (p.mode == ThemeMode.system &&
            WidgetsBinding.instance.platformDispatcher.platformBrightness ==
                Brightness.dark);
    final state = (
      enabled,
      days,
      opacity,
      locked,
      fontSize,
      textColor,
      dark,
      p.accentIndex,
      today,
      p.entries,
    );
    if (!force && (_last == state || (windows && !enabled && _last == false))) {
      return;
    }
    _last = windows && !enabled ? false : state;
    // Launchers can redraw after midnight without spinning up Flutter.
    // Keep a month plus a full seven-day view on Android only.
    final end = addDays(today, android ? 37 : days);
    final visible = [
      if (android || enabled)
        for (final item in p.entries)
          if (!item.done && !item.day.isBefore(today) && item.day.isBefore(end))
            item,
    ];
    final range = (today, days);
    final payload = <String, Object>{
      ...settings,
      'enabled': android || enabled,
      'today': dayKey(today),
      'dark': dark,
      'accent': palettes[p.accentIndex].$2.toARGB32(),
      'items': [
        for (final item in visible)
          {
            'id': item.id,
            'modified': item.modified,
            'title': item.title,
            'time': item.allDay ? '全天' : clock(item.start),
            'day': dayKey(item.day),
            'color': accents[item.category].toARGB32(),
          },
      ],
    };
    // Several local saves can share a clock tick. Preserve the actual edit
    // through coalesced updates, even if a lifecycle refresh follows it.
    if (windows && editedId != null) _editedId = editedId;
    final revision = ++_revision;
    pending = pending.then((_) async {
      if (_disposed) return;
      if (android) {
        await _call('update', payload);
        return;
      }
      // Do not replay intermediate lists after rapid saves or a slow platform call.
      if (revision != _revision) return;
      final previous = _displayed;
      if (previous != null && _displayedRange == range) {
        Entry? newest;
        for (final item in visible) {
          if (previous[item.id] == item.modified) continue;
          if (item.id == _editedId) {
            newest = item;
            break;
          }
          if (newest == null || item.modified > newest.modified) newest = item;
        }
        if (newest != null) payload['revealId'] = newest.id;
      }
      for (var attempt = 0; attempt < 2; attempt++) {
        if (_disposed || revision != _revision) return;
        final reply = await _call('update', payload);
        if (_disposed) return;
        if (reply?['pinned'] == payload['enabled']) {
          _displayed = payload['enabled'] == true
              ? {for (final item in visible) item.id: item.modified}
              : null;
          _displayedRange = range;
          if (revision == _revision) _editedId = null;
          return;
        }
        if (attempt == 0 && revision == _revision) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      _last = null;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    if (_planner != null) {
      WidgetsBinding.instance.removeObserver(this);
      channel.setMethodCallHandler(null);
    }
    action.dispose();
    super.dispose();
  }
}
