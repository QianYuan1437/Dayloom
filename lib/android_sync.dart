import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'planner.dart';

/// JobScheduler owns background timing. Both the activity and JobService
/// use this same Planner, including during a cold start or an in-flight edit.
abstract final class AndroidSync {
  static const _channel = MethodChannel('dayloom/background_sync');
  static final error = ValueNotifier<String?>(null);

  static int _interval(Planner p) =>
      p.automatic && p.background && p.config != null
      ? max(15, p.syncMinutes)
      : 0;

  static Future<void> connect(Planner p) async {
    await p.connect(refreshNow: false);

    int? previous;
    Future<void> schedule() async {
      // An unavailable vault is not a disconnect. Keep the job so that
      // the next run can retry after the device has been unlocked.
      if (p.config == null &&
          p.syncError != null &&
          p.automatic &&
          p.background) {
        return;
      }
      final minutes = _interval(p);
      if (previous == minutes) return;
      previous = minutes;
      bool ok;
      try {
        ok = await _channel.invokeMethod<bool>('schedule', minutes) == true;
      } on PlatformException {
        ok = false;
      } on MissingPluginException {
        ok = false;
      }
      if (minutes != previous) return;
      error.value = ok ? null : '系统未能更新后台同步任务，请重新打开应用。';
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method != 'sync') throw MissingPluginException();
      // Check again here in case a request was queued before cancellation.
      if (_interval(p) > 0 && !p.busy) {
        await p.sync();
      }
      // The headless engine can be destroyed as soon as the job returns.
      await Future.wait([p.reminders.pending, p.board.pending]);
      // The next periodic job retries network or authentication failures.
      // Do not ask JobScheduler for extra immediate retries on invalid keys.
      return true;
    });
    p.addListener(() => unawaited(schedule()));
    await schedule();
    p.refresh();
  }
}
