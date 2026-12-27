import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'entry.dart';
import 'appearance.dart';
import 'updates.dart';
import 'reminders.dart';
import 'desktop.dart';
import 'storage.dart';
import 'oss.dart';
import 'style.dart' show palettes, accents;

part 'todo_board.dart';

typedef RowData = Map<String, dynamic>;
typedef Exchange =
    Future<List<RowData>> Function(OssConfig, String, List<RowData>);

class Planner extends ChangeNotifier {
  Planner({
    this.directory,
    this.exchange,
    Reminders? reminders,
    TodoBoard? board,
  }) : board = board ?? TodoBoard(),
       reminders = reminders ?? Reminders() {
    this.reminders.savePreferences = _save;
  }
  final Reminders reminders;
  final TodoBoard board;
  bool remindersOn = true;
  List<Entry> get reminderEntries => remindersOn ? entries : const [];
  final Directory? directory;
  final Exchange? exchange;
  final releases = ReleaseCheck();
  final _vault = const FlutterSecureStorage(
    wOptions: WindowsOptions(useBackwardCompatibility: false),
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _key = 'dayloom_oss_v1';
  String device = uniqueId();
  Map<String, Entry> _items = {};
  List<Entry> _entries = [];
  List<Entry> get entries => _entries;
  ThemeMode mode = ThemeMode.system;
  WindowPreset preset = WindowPreset.standard;
  int accentIndex = 0;
  WindowEffect effect = WindowEffect.solid;
  int iconIndex = -1;
  final Map<String, int> _opacity = {};
  int opacityPercent(bool dark) =>
      _opacity[effect.name] ??
      switch (effect) {
        WindowEffect.solid => 100,
        WindowEffect.mica => 26,
        WindowEffect.acrylic => 44,
        WindowEffect.transparent => dark ? 80 : 74,
      };

  // A drag may generate dozens of events. Only commit the final value.
  void setOpacity(double value, {bool preview = false}) {
    if (effect == WindowEffect.solid) return;
    _opacity[effect.name] = value.round().clamp(20, 100);
    if (preview) {
      notifyListeners();
    } else {
      _save();
    }
  }

  bool background = true, closeToTray = true, autoUpdate = true;
  bool inBackground = false;
  int startPage = 0;
  int syncMinutes = 5;
  bool automatic = true, busy = false, pending = false;
  OssConfig? config;
  String? syncError, storageError;
  DateTime? lastSync;
  int _generation = 0;
  Timer? _debounce, _periodic;
  RandomAccessFile? _lock;

  File get _file => File('${directory!.path}/planner.json');
  Future<void> load({Directory? legacy}) async {
    final dir = directory!;
    await dir.create(recursive: true);
    _lock = await File('${dir.path}/planner.lock').open(mode: FileMode.append);
    await _lock!.lock(FileLock.exclusive);
    if (legacy != null && legacy.path != dir.path) {
      await migrateLegacy(dir, legacy);
    }
    if (await _file.exists()) {
      final json = jsonDecode(await _file.readAsString()) as RowData;
      if (json['version'] != 1) {
        throw const FormatException();
      }
      device = json['device'] as String;
      board._restore(json['board']);
      mode = ThemeMode.values.byName(json['theme']);
      preset =
          WindowPreset.values
              .where((x) => x.name == json['window'])
              .firstOrNull ??
          WindowPreset.standard;
      accentIndex = (json['accent'] as int? ?? 0).clamp(0, 7);
      effect = WindowEffect.restore(json['effect']);
      final saved = json['opacity'];
      if (saved is Map) {
        for (final option in WindowEffect.values) {
          final percent = saved[option.name];
          if (option != WindowEffect.solid && percent is int) {
            _opacity[option.name] = percent.clamp(20, 100);
          }
        }
      }
      iconIndex = (json['icon'] as int? ?? -1).clamp(-1, 7);
      if (snoozeOptions.containsKey(json['snoozeMinutes'])) {
        reminders.snoozeMinutes = json['snoozeMinutes'] as int;
      }
      if (json['alarmSound'] is String) {
        reminders.restoreSound(json['alarmSound'] as String);
      }
      reminders.restoreSnoozes(json['snoozes']);
      remindersOn = json['remindersOn'] as bool? ?? true;
      background = json['background'] as bool? ?? true;
      closeToTray = json['tray'] as bool? ?? true;
      autoUpdate = json['updates'] as bool? ?? true;
      startPage = (json['startPage'] as int? ?? 0).clamp(0, 2);
      if ([5, 15, 30, 60].contains(json['minutes'])) {
        syncMinutes = json['minutes'];
      }
      automatic = json['auto'] as bool;
      pending = json['pending'] as bool;
      lastSync = DateTime.tryParse(json['last'] ?? '');
      _replace((json['entries'] as List).cast<RowData>().map(Entry.fromJson));
    }
  }

  Future<void> connect({bool refreshNow = true}) async {
    try {
      final raw = await _vault.read(key: _key);
      if (raw != null) {
        final c = jsonDecode(raw);
        config = OssConfig(
          region: c['region'],
          bucket: c['bucket'],
          prefix: c['prefix'],
          accessKeyId: c['key'],
          accessKeySecret: c['secret'],
        );
      }
    } catch (_) {
      syncError = '无法读取安全存储，请解锁系统密钥环后重新打开应用。';
    }
    _scheduleRefresh();
    notifyListeners();
    if (refreshNow) refresh();
  }

  void _scheduleRefresh() {
    _periodic?.cancel();
    if (config != null && automatic) {
      _periodic = Timer.periodic(
        Duration(minutes: syncMinutes),
        (_) => refresh(),
      );
    }
  }

  void refresh() {
    if (Platform.isAndroid &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (inBackground && !background) return;
    if (automatic && config != null) {
      unawaited(sync());
    }
  }

  Future<bool> configure(OssConfig? c) async {
    if (busy) {
      return false;
    }
    busy = true;
    notifyListeners();
    try {
      if (c == null) {
        await _vault.delete(key: _key);
      } else {
        await _vault.write(
          key: _key,
          value: jsonEncode({
            'region': c.region,
            'bucket': c.bucket,
            'prefix': c.prefix,
            'key': c.accessKeyId,
            'secret': c.accessKeySecret,
          }),
        );
      }
      config = c;
      _scheduleRefresh();
      lastSync = null;
      pending = true;
      syncError = null;
      _save();
      return true;
    } catch (_) {
      syncError = '写入安全存储失败，请检查系统密钥环。';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void _replace(Iterable<Entry> data) {
    _items = {for (final e in data) e.id: e};
    _entries = _items.values.where((e) => !e.deleted).toList()
      ..sort(Entry.compare);
  }

  void put(Iterable<Entry> batch) {
    final changes = <Entry>[];
    for (final e in batch) {
      final stamp = max(
        DateTime.now().microsecondsSinceEpoch,
        (_items[e.id]?.modified ?? 0) + 1,
      );
      changes.add(e.change(modified: stamp));
    }
    _replace([..._items.values, ...changes]);
    _generation++;
    pending = true;
    _save(editedId: changes.firstOrNull?.id);
    if (automatic && config != null) {
      _schedule();
    }
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), refresh);
  }

  void preferences({
    ThemeMode? theme,
    bool? auto,
    int? accent,
    int? page,
    WindowPreset? window,
    int? minutes,
    bool? background,
    bool? remindersOn,
    int? snoozeMinutes,
    bool? tray,
    bool? updates,
    WindowEffect? effect,
    int? icon,
  }) {
    if (snoozeMinutes != null && snoozeOptions.containsKey(snoozeMinutes)) {
      reminders.snoozeMinutes = snoozeMinutes;
    }
    this.remindersOn = remindersOn ?? this.remindersOn;
    if (remindersOn == false) {
      unawaited(reminders.preview.cancel());
    }
    this.background = background ?? this.background;
    closeToTray = tray ?? closeToTray;
    if (updates != null && updates != autoUpdate) {
      autoUpdate = updates;
      if (Desktop.ready) releases.automatic(updates);
    }
    this.effect = effect ?? this.effect;
    iconIndex = icon ?? iconIndex;
    preset = window ?? preset;
    accentIndex = accent ?? accentIndex;
    startPage = page ?? startPage;
    syncMinutes = minutes ?? syncMinutes;
    mode = theme ?? mode;
    automatic = auto ?? automatic;
    if (auto != null || minutes != null) _scheduleRefresh();
    _save();
    if (auto == true) {
      refresh();
    }
  }

  void _save({String? editedId}) {
    if (directory != null) {
      try {
        final body = jsonEncode({
          'version': 1,
          'device': device,
          if (board.supported) 'board': board.settings,
          'theme': mode.name,
          'accent': accentIndex,
          'startPage': startPage,
          'window': preset.name,
          'minutes': syncMinutes,
          'background': background,
          'remindersOn': remindersOn,
          'snoozeMinutes': reminders.snoozeMinutes,
          if (!reminders.android && reminders.customRingtone)
            'alarmSound': reminders.soundPath,
          if (!reminders.android)
            'snoozes': reminders.localSnoozes(reminderEntries),
          'tray': closeToTray,
          'updates': autoUpdate,
          'effect': effect.name,
          'opacity': _opacity,
          'icon': iconIndex,
          'auto': automatic,
          'last': lastSync?.toIso8601String(),
          'pending': pending,
          'entries': _items.values.toList(),
        });
        final tmp = File('${_file.path}.new');
        tmp.writeAsStringSync(body, flush: true);
        tmp.renameSync(_file.path);
        storageError = null;
      } catch (_) {
        storageError = '本地保存失败，请检查磁盘空间和权限，暂勿退出。';
      }
    }
    if (storageError == null) {
      reminders.update(reminderEntries);
      board.update(editedId: editedId);
    }
    notifyListeners();
  }

  void retrySave() => _save();
  Future<void> sync() async {
    final c = config;
    if (c == null || busy) {
      return;
    }
    final generation = _generation;
    busy = true;
    syncError = null;
    notifyListeners();
    List<RowData> local() => _items.values.map((e) => e.toJson()).toList();
    try {
      final result =
          await (exchange?.call(c, device, local()) ??
              OssClient(
                c,
                validateRecord: Entry.fromJson,
              ).sync(device, local()));
      final merged = mergeRecords([...result, ...local()]);
      _replace(merged.map(Entry.fromJson));
      lastSync = DateTime.now();
      pending = generation != _generation;
      _save();
      if (pending && automatic) {
        _schedule();
      }
    } on OssException catch (e) {
      syncError = e.toString();
    } catch (_) {
      syncError = '同步未完成，请检查网络、授权和云端数据格式。';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _periodic?.cancel();
    _debounce?.cancel();
    board.dispose();
    reminders.dispose();
    releases.dispose();
    _lock?.closeSync();
    super.dispose();
  }
}
