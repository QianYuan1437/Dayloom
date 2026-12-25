import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'entry.dart';
import 'planner.dart';
import 'style.dart';

/// Permissions are local to a device even when an alarm came from OSS.
class ReminderAccess extends StatelessWidget {
  const ReminderAccess(
    this.planner, {
    super.key,
    this.compact = false,
    this.alarm = true,
  });
  final Planner planner;
  final bool compact, alarm;

  @override
  Widget build(BuildContext context) {
    final service = planner.reminders;
    if (!planner.remindersOn) {
      return compact ? const Text('本机提醒已关闭，可在设置中开启。') : const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: service,
      builder: (c, _) {
        final blocked = !service.notifications;
        final late = service.android && !service.exact;
        final needsScreen = alarm && service.android && !service.fullScreen;
        final status =
            service.error ??
            (blocked
                ? '系统通知未开启'
                : late
                ? '未授权精确闹钟，提醒可能延迟'
                : needsScreen
                ? '未允许锁屏全屏显示，闹钟将通过通知提醒'
                : service.android && alarm
                ? '通知、精确闹钟和锁屏全屏显示已开启'
                : '系统通知已开启');
        if (compact &&
            !late &&
            !blocked &&
            !needsScreen &&
            service.error == null) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            children: [
              Text(
                status,
                style: type(
                  13,
                  color: blocked || service.error != null
                      ? c.colors.error
                      : c.muted,
                ),
              ),
              if (!compact && service.soundFallback)
                Text(
                  '自选音频无法播放，已改用系统铃声。',
                  style: type(13, color: c.colors.error),
                ),
              if (service.error != null)
                TextButton(
                  onPressed: () => service.refresh(planner.reminderEntries),
                  child: const Text('重试'),
                ),
              if (!compact || blocked)
                TextButton(
                  onPressed: () => service.settings(),
                  child: const Text('通知设置'),
                ),
              if (late && !blocked)
                TextButton(
                  onPressed: () => service.settings('exact'),
                  child: const Text('允许精确闹钟'),
                ),
              if (alarm &&
                  service.android &&
                  !blocked &&
                  (!compact || needsScreen))
                TextButton(
                  onPressed: () => service.settings('fullScreen'),
                  child: Text(needsScreen ? '允许锁屏全屏显示' : '全屏设置'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class AlarmTestButtons extends StatelessWidget {
  const AlarmTestButtons(this.planner, {super.key});
  final Planner planner;

  @override
  Widget build(BuildContext context) {
    final service = planner.reminders;
    final test = service.preview;
    return ListenableBuilder(
      listenable: test,
      builder: (c, _) {
        if (test.active) {
          final seconds = test.remaining;
          final label = test.ringing
              ? '测试闹钟已触发'
              : seconds == 0
              ? '等待系统提醒'
              : seconds <= 10 && service.android
              ? '请锁屏 · $seconds 秒'
              : seconds < 60
              ? '$seconds 秒后提醒'
              : '${seconds ~/ 60} 分 ${two(seconds % 60)} 秒';
          return Row(
            children: [
              Expanded(
                child: Text(label, style: type(14, color: c.green)),
              ),
              gap(6),
              TextButton(
                onPressed: test.cancel,
                child: Text(test.ringing ? '停止测试' : '取消测试'),
              ),
            ],
          );
        }
        final delayTip = service.android
            ? '10 秒后响铃，点按后可锁屏测试全屏闹钟'
            : '10 秒后响铃，点按后可收起到托盘';
        final buttons = [
          FilledButton.tonal(
            onPressed: test.busy ? null : () => test.start(),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('立即测试'),
          ),
          Tooltip(
            message: delayTip,
            child: OutlinedButton(
              onPressed: test.busy ? null : () => test.start(delayed: true),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('10 秒后'),
            ),
          ),
        ];
        if (MediaQuery.textScalerOf(c).scale(14) > 18) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: buttons,
          );
        }
        return Row(
          children: [
            Expanded(child: buttons.first),
            gap(8),
            Expanded(child: buttons.last),
          ],
        );
      },
    );
  }
}

class ReminderField extends StatelessWidget {
  const ReminderField({
    super.key,
    required this.planner,
    required this.day,
    required this.allDay,
    required this.start,
    required this.mode,
    required this.minutes,
    required this.onMode,
    required this.onMinutes,
    required this.done,
  });
  final Planner planner;
  final DateTime day;
  final bool allDay, done;
  final int start, minutes;
  final AlertMode mode;
  final ValueChanged<AlertMode> onMode;
  final ValueChanged<int> onMinutes;

  Future<void> pickTime(BuildContext context) async {
    final choice = await showTimePicker(
      context: context,
      helpText: '选择全天日程提醒时间',
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (context.mounted && choice != null) {
      onMinutes(choice.hour * 60 + choice.minute);
    }
  }

  Future<void> custom(BuildContext context) async {
    final value = await showDialog<int>(
      context: context,
      builder: (c) => const _LeadDialog(),
    );
    if (context.mounted && value != null) onMinutes(value);
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final at = DateTime(
      day.year,
      day.month,
      day.day,
      0,
      allDay ? minutes : start - minutes,
    );
    final passed = !at.isAfter(DateTime.now());
    final time = '${at.month}月${at.day}日 ${clock(at.hour * 60 + at.minute)}';
    final on = mode != AlertMode.off;
    Widget line(IconData icon, String label, Widget field) => LayoutBuilder(
      builder: (c, box) {
        final caption = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: on ? c.green : c.muted),
            gap(8),
            Flexible(child: Text(label, style: type(14))),
          ],
        );
        if (box.maxWidth < 286 || MediaQuery.textScalerOf(c).scale(14) > 18) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [caption, gap(6), field],
          );
        }
        return Row(
          children: [
            Expanded(child: caption),
            gap(6),
            SizedBox(width: box.maxWidth < 340 ? 166 : 202, child: field),
          ],
        );
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        line(
          Icons.notifications_active_outlined,
          '日程提醒',
          RoundedChoice<AlertMode>(
            label: '日程提醒',
            value: mode,
            options: {
              for (final option in AlertMode.values) option: option.label,
            },
            onSelected: (value) {
              onMode(value);
              if (value != AlertMode.off && planner.remindersOn) {
                unawaited(planner.reminders.request());
              }
            },
          ),
        ),
        if (on) ...[
          gap(8),
          line(
            Icons.schedule_rounded,
            '提醒时间',
            allDay
                ? OutlinedButton(
                    onPressed: () => pickTime(c),
                    child: Text('当天 ${clock(minutes)}'),
                  )
                : RoundedChoice<int>(
                    label: '提醒时间',
                    value: minutes,
                    options: {
                      ...leadTimes,
                      if (!leadTimes.containsKey(minutes))
                        minutes: '提前 $minutes 分钟',
                      -1: '自定义分钟数',
                    },
                    onSelected: (n) {
                      if (n == -1) {
                        unawaited(custom(c));
                      } else {
                        onMinutes(n);
                      }
                    },
                  ),
          ),
          gap(8),
          Container(
            decoration: BoxDecoration(color: c.mint, borderRadius: radius(14)),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(
                  mode == AlertMode.alarm
                      ? Icons.alarm_rounded
                      : Icons.notifications_outlined,
                  size: 17,
                  color: c.green,
                ),
                gap(8),
                Expanded(
                  child: Text(
                    done
                        ? '已完成，提醒已暂停'
                        : passed
                        ? '$time 已过，本次不会提醒'
                        : '$time · ${mode.label}',
                    style: type(13, color: c.green),
                  ),
                ),
              ],
            ),
          ),
          ReminderAccess(
            planner,
            compact: true,
            alarm: mode == AlertMode.alarm,
          ),
        ],
      ],
    );
  }
}

class _LeadDialog extends StatefulWidget {
  const _LeadDialog();
  @override
  State<_LeadDialog> createState() => _LeadDialogState();
}

class _LeadDialogState extends State<_LeadDialog> {
  String input = '';
  String? error;
  void submit() {
    final value = int.tryParse(input);
    if (value == null || value < 1 || value > 10080) {
      setState(() => error = '请填写 1 至 10080 分钟');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('提前多久提醒？'),
    scrollable: true,
    content: TextField(
      autofocus: true,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(5),
      ],
      decoration: InputDecoration(
        hintText: '最多提前 7 天',
        suffixText: '分钟',
        errorText: error,
      ),
      onChanged: (v) => input = v,
      onSubmitted: (_) => submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: submit, child: const Text('确定')),
    ],
  );
}
