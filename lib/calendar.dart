import 'package:flutter/material.dart';
import 'entry.dart';
import 'style.dart';

class CalendarGrid extends StatelessWidget {
  final bool week, compact;
  final DateTime selected;
  final ValueChanged<DateTime> select;
  final Map<DateTime, List<Entry>> byDay;
  const CalendarGrid(
    this.selected,
    this.select,
    this.byDay, {
    super.key,
    this.week = false,
    this.compact = false,
  });
  @override
  Widget build(BuildContext context) {
    final c = context;
    final today = dateOnly(DateTime.now());
    final first = week ? selected : DateTime(selected.year, selected.month);
    final monday = addDays(first, 1 - first.weekday);
    final count = week
        ? 1
        : ((first.weekday - 1 + DateTime(first.year, first.month + 1, 0).day) /
                  7)
              .ceil();
    Widget cell(DateTime day) {
      final active = day == selected;
      final other = !week && day.month != selected.month;
      final items = byDay[day] ?? [];
      final color = active
          ? c.colors.onPrimary
          : day == today
          ? c.green
          : other
          ? c.muted.withValues(alpha: .5)
          : c.ink;
      final mark = items.map((e) => e.category).toSet().take(3);
      return Expanded(
        child: Padding(
          padding: EdgeInsets.all(week ? 2 : 1),
          child: Material(
            color: active
                ? c.green
                : day == today
                ? c.mint
                : Colors.transparent,
            borderRadius: radius(week ? 18 : 13),
            child: InkWell(
              borderRadius: radius(week ? 18 : 13),
              onTap: day.year < 1900 || day.year > 2199
                  ? null
                  : () => select(day),
              child: Semantics(
                label: '${dateLabel(day)}，${items.length} 项',
                selected: active,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    vertical: week
                        ? 12
                        : compact
                        ? 4
                        : 6,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (week) ...[
                        Text(
                          weekdays[day.weekday - 1],
                          style: type(
                            12,
                            color: active
                                ? c.colors.onPrimary.withValues(alpha: .85)
                                : c.muted,
                          ),
                        ),
                        gap(6),
                      ],
                      Text(
                        '${day.day}',
                        style: type(
                          week
                              ? 19
                              : compact
                              ? 13
                              : 16,
                          color: color,
                          weight: active || day == today
                              ? FontWeight.w800
                              : FontWeight.w500,
                        ),
                      ),
                      gap(4),
                      SizedBox(
                        height: 5,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (final i in mark)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 1,
                                ),
                                child: dot(
                                  active
                                      ? (c.dark ? c.colors.onPrimary : gold)
                                      : c.accent(i),
                                  4,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!week)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                for (final d in weekdays)
                  Expanded(
                    child: Center(
                      child: Text(d, style: type(12, color: c.muted)),
                    ),
                  ),
              ],
            ),
          ),
        for (int r = 0; r < count; r++)
          Row(
            children: [
              for (int i = 0; i < 7; i++) cell(addDays(monday, r * 7 + i)),
            ],
          ),
      ],
    );
  }
}

class EntryTile extends StatelessWidget {
  final Entry e;
  final VoidCallback edit, toggle;
  const EntryTile(this.e, this.edit, this.toggle, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = context;
    final color = e.done ? c.muted : c.accent(e.category);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: c.panelColor,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: c.line),
          borderRadius: radius(19),
        ),
        child: InkWell(
          borderRadius: radius(19),
          onTap: edit,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 15, 6, 15),
            child: Row(
              children: [
                SizedBox(
                  width: 62,
                  child: Column(
                    children: [
                      Text(
                        e.allDay ? '全天' : clock(e.start),
                        style: type(15, color: e.done ? c.muted : c.ink),
                      ),
                      if (!e.allDay) ...[
                        gap(3),
                        Text(
                          clock(e.end),
                          style: type(
                            12,
                            color: c.muted,
                            weight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                gap(6),
                Container(
                  height: 44,
                  width: 3,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: radius(),
                  ),
                ),
                gap(14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: type(16, color: e.done ? c.muted : c.ink)
                            .copyWith(
                              decoration: e.done
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                      ),
                      if (e.alertAt != null) ...[
                        gap(4),
                        Row(
                          children: [
                            Icon(
                              e.alert == AlertMode.alarm
                                  ? Icons.alarm_rounded
                                  : Icons.notifications_outlined,
                              size: 15,
                              color: c.green,
                            ),
                            gap(4),
                            Flexible(
                              child: Text(
                                '${e.alert.label} · ${e.alertLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(12, color: c.green),
                              ),
                            ),
                          ],
                        ),
                      ],
                      gap(5),
                      Row(
                        children: [
                          Icon(
                            categoryIcons[e.category],
                            size: 14,
                            color: color,
                          ),
                          gap(4),
                          Text(
                            categories[e.category],
                            style: type(12, color: color),
                          ),
                          if (e.note.isNotEmpty) ...[
                            gap(8),
                            Expanded(
                              child: Text(
                                e.note,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(
                                  12,
                                  color: c.muted,
                                  weight: FontWeight.w400,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: e.done ? '标记为未完成' : '标记完成',
                  onPressed: toggle,
                  icon: Icon(
                    e.done
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: e.done ? c.green : c.muted.withValues(alpha: .5),
                    size: 25,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
