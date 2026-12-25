import 'package:flutter/material.dart';
import 'entry.dart';
import 'planner.dart';
import 'reminder_controls.dart';
import 'style.dart';

Future<DateTime?> pickDay(BuildContext c, DateTime day) => showDatePicker(
  context: c,
  initialDate: day,
  firstDate: DateTime(1900),
  lastDate: DateTime(2199, 12, 31),
);

class Editor extends StatefulWidget {
  final DateTime day;
  final Entry? original;
  final Planner planner;
  final int? category;
  const Editor(
    this.planner,
    this.day, {
    super.key,
    this.original,
    this.category,
  });
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  Entry? get original => widget.original;
  late final title = TextEditingController(text: original?.title),
      note = TextEditingController(text: original?.note);
  late DateTime day = original?.day ?? widget.day;
  late int category = original?.category ?? widget.category ?? 0;
  late bool all = original?.allDay ?? false;
  late int start = (original != null && !all) ? original!.start : defaultHour();
  late int end = (original != null && !all) ? original!.end : start + 60;
  late AlertMode alert = original?.alert ?? AlertMode.off;
  late int lead =
      original != null && !original!.allDay && alert != AlertMode.off
      ? original!.alertMinutes
      : 0;
  late int at = original?.allDay == true && original?.alert != AlertMode.off
      ? original!.alertMinutes
      : 540;
  int repeat = 1;
  String? error;
  int defaultHour() => day == dateOnly(DateTime.now())
      ? (DateTime.now().hour + 1).clamp(8, 22) * 60
      : 540;
  @override
  void dispose() {
    title.dispose();
    note.dispose();
    super.dispose();
  }

  Future<void> time(bool first) async {
    final n = first ? start : end;
    final result = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: n ~/ 60, minute: n % 60),
      builder: (c, w) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: w!,
      ),
    );
    if (result != null && mounted) {
      final minutes = result.hour * 60 + result.minute;
      setState(() {
        if (first) {
          end = (minutes + (end - start).clamp(1, 1439)).clamp(0, 1439);
          start = minutes;
        } else {
          end = minutes;
        }
        error = null;
      });
    }
  }

  Future<void> submit() async {
    if (title.text.trim().isEmpty) {
      setState(() => error = '请填写标题');
      return;
    }
    if (!all && start >= end) {
      setState(() => error = '结束时间须晚于开始时间，请在同一天内安排。');
      return;
    }
    if (addDays(day, 7 * (repeat - 1)).year > 2199) {
      setState(() => error = '重复日期超出范围');
      return;
    }
    final first = Entry(
      id: original?.id ?? uniqueId(),
      title: title.text.trim(),
      note: note.text.trim(),
      day: day,
      category: category,
      start: all ? -1 : start,
      end: all ? -1 : end,
      done: original?.done ?? false,
      alert: alert,
      alertMinutes: alert == AlertMode.off
          ? 0
          : all
          ? at
          : lead,
    );
    final items = [
      first,
      for (int i = 1; i < repeat; i++)
        first.change(id: uniqueId(), day: addDays(day, i * 7)),
    ];
    if (widget.planner.entries.any((e) => items.any(e.overlaps))) {
      if (!await confirm(context, '时间有重叠', '这段时间已有其他安排，仍要保存吗？', '仍然保存') ||
          !mounted) {
        return;
      }
    }
    if (original != null &&
        !widget.planner.entries.any(
          (e) => e.id == original!.id && e.modified == original!.modified,
        )) {
      if (!await confirm(
            context,
            '日程有更新',
            '编辑期间这项安排已被修改或删除，要用本次内容覆盖吗？',
            '覆盖',
          ) ||
          !mounted) {
        return;
      }
    }
    Navigator.pop(context, items);
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      original == null ? '新建日程' : '编辑日程',
                      style: type(22),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(c),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              gap(),
              TextField(
                controller: title,
                autofocus: true,
                maxLength: 100,
                style: type(18),
                decoration: const InputDecoration(
                  hintText: '想安排什么？',
                  counterText: '',
                ),
              ),
              gap(10),
              Wrap(
                spacing: 6,
                children: [
                  for (int i = 0; i < categories.length; i++)
                    ChoiceChip(
                      label: categoryLabel(c, i),
                      selected: category == i,
                      showCheckmark: false,
                      selectedColor: c.accent(i).withValues(alpha: .17),
                      side: BorderSide(
                        color: category == i ? c.accent(i) : c.line,
                      ),
                      onSelected: (_) => setState(() => category = i),
                    ),
                ],
              ),
              gap(8),
              TextButton.icon(
                onPressed: () async {
                  final d = await pickDay(c, day);
                  if (d != null && mounted) {
                    setState(() => day = d);
                  }
                },
                icon: const Icon(Icons.calendar_month_rounded),
                label: Text('${day.year}年${dateLabel(day)}'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('全天'),
                value: all,
                onChanged: (v) => setState(() => all = v),
              ),
              if (!all)
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => time(true),
                        child: Text(clock(start), style: type(17)),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: Icon(Icons.arrow_forward_rounded, size: 18),
                    ),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => time(false),
                        child: Text(clock(end), style: type(17)),
                      ),
                    ),
                  ],
                ),
              gap(10),
              ReminderField(
                planner: widget.planner,
                day: day,
                allDay: all,
                start: start,
                mode: alert,
                minutes: all ? at : lead,
                done: original?.done ?? false,
                onMode: (value) => setState(() => alert = value),
                onMinutes: (value) => setState(() {
                  if (all) {
                    at = value;
                  } else {
                    lead = value;
                  }
                }),
              ),
              if (original == null) ...[
                gap(10),
                RoundedChoice<int>(
                  label: '重复安排',
                  value: repeat,
                  options: {
                    for (final n in [1, 2, 4, 8, 12])
                      n: n == 1 ? '不重复' : '每周一次，共 $n 次',
                  },
                  onSelected: (v) => setState(() => repeat = v),
                ),
                if (repeat > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '将创建 $repeat 条可单独编辑的日程。',
                      style: type(12, color: c.muted),
                    ),
                  ),
              ],
              gap(),
              TextField(
                controller: note,
                minLines: 2,
                maxLines: 4,
                maxLength: 2000,
                decoration: const InputDecoration(
                  hintText: '地点或备注（选填）',
                  counterText: '',
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!, style: type(14, color: c.colors.error)),
                ),
              gap(20),
              Row(
                children: [
                  if (original != null)
                    TextButton.icon(
                      onPressed: () async {
                        if (await confirm(
                              c,
                              '删除日程',
                              '删除“${original!.title}”？同步后，其他设备也会移除此项。',
                              '删除',
                            ) &&
                            c.mounted) {
                          Navigator.pop(c, <Entry>[]);
                        }
                      },
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('删除'),
                      style: TextButton.styleFrom(
                        foregroundColor: c.colors.error,
                      ),
                    ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: submit,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('保存日程'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(120, 46),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
