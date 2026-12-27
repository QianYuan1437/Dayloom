import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'calendar.dart';
import 'android_sync.dart';
import 'appearance.dart';
import 'tray.dart';
import 'desktop.dart';
import 'storage.dart';
import 'editor.dart';
import 'entry.dart';
import 'planner.dart';
import 'scroll.dart';
import 'settings.dart';
import 'style.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final legacy = await getApplicationSupportDirectory();
    final root = Platform.isWindows
        ? await chooseStorage(File(Platform.resolvedExecutable).parent, legacy)
        : legacy;
    final p = Planner(directory: root);
    await p.load(legacy: legacy);
    await Desktop.initialize(p.preset);
    final session = Desktop.ready ? DesktopSession(p) : null;
    if (session != null) {
      await session.start(args.contains('--silent'));
      p.releases.automatic(p.autoUpdate);
    }
    p.reminders.start(p.reminderEntries);
    p.board.start(p, show: session?.show);
    runApp(Dayloom(p, hide: session?.hide));
    unawaited(Platform.isAndroid ? AndroidSync.connect(p) : p.connect());
  } catch (e) {
    if (Desktop.supported) await Desktop.showErrorWindow();
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              e is FileSystemException
                  ? '无法打开本地日程。请检查是否已经启动 Dayloom，或目录是否可写。'
                  : '无法读取本地日程，原文件已保留。请检查 planner.json。',
            ),
          ),
        ),
      ),
    );
  }
}

class Dayloom extends StatelessWidget {
  final Planner planner;
  final VoidCallback? hide;
  const Dayloom(this.planner, {super.key, this.hide});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: planner,
    builder: (c, _) => MaterialApp(
      title: 'Dayloom',
      scrollBehavior: const DayloomScrollBehavior(),
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light, planner.accentIndex),
      darkTheme: theme(Brightness.dark, planner.accentIndex),
      themeMode: planner.mode,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) {
        if (Desktop.ready) {
          return AppearanceFrame(
            planner,
            child: Overlay.wrap(
              child: DesktopFrame(planner, child!, hide: hide),
            ),
          );
        }
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: context.dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          child: child!,
        );
      },
      home: Home(planner),
    ),
  );
}

const labels = ['日程', '月历', '记录', '设置'];
const icons = [
  Icons.view_agenda_outlined,
  Icons.calendar_month_outlined,
  Icons.manage_search_rounded,
  Icons.tune_rounded,
];

class Home extends StatefulWidget {
  final Planner planner;
  const Home(this.planner, {super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  Planner get p => widget.planner;
  DateTime today = dateOnly(DateTime.now());
  late DateTime day = today;
  int page = 0, status = 0;
  int? filter;
  final query = TextEditingController();
  final scroll = ScrollController();
  late Timer ticker;
  Map<DateTime, List<Entry>> dates = {};
  @override
  void initState() {
    super.initState();
    page = p.startPage;
    p.board.action.addListener(_boardAction);
    if (p.board.action.value != null) _boardAction();
    p.reminders.openId.addListener(_openReminder);
    if (p.reminders.openId.value != null) _openReminder();
    WidgetsBinding.instance.addObserver(this);
    ticker = Timer.periodic(const Duration(minutes: 1), (_) => updateDay());
  }

  void _boardAction() {
    final target = p.board.action.value;
    if (target == null) return;
    p.board.action.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final event = target.id == null
          ? null
          : p.entries.where((e) => e.id == target.id).firstOrNull;
      if (target.method == 'open' && event == null) return;
      jump(0);
      select(event?.day ?? dateOnly(DateTime.now()));
      if (target.method != 'today') unawaited(edit(event));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _openReminder() {
    final id = p.reminders.openId.value;
    if (id == null) return;
    p.reminders.openId.value = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final event = p.entries.where((e) => e.id == id).firstOrNull;
      if (event == null) return;
      jump(0);
      select(event.day);
      unawaited(edit(event));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void updateDay() {
    final now = dateOnly(DateTime.now());
    if (now != today || (p.board.windows && p.board.error != null)) {
      p.board.update(force: true);
    }
    if (now != today) {
      setState(() {
        if (day == today) {
          day = now;
        }
        today = now;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      updateDay();
      p.inBackground = false;
      p.reminders.refresh(p.reminderEntries);
      p.refresh();
    } else if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      p.inBackground = true;
    }
  }

  @override
  void dispose() {
    ticker.cancel();
    p.board.action.removeListener(_boardAction);
    p.reminders.openId.removeListener(_openReminder);
    WidgetsBinding.instance.removeObserver(this);
    query.dispose();
    scroll.dispose();
    super.dispose();
  }

  void jump(int i) {
    FocusScope.of(context).unfocus();
    if (scroll.hasClients) {
      scroll.jumpTo(0);
    }
    setState(() {
      page = i;
      filter = null;
      status = 0;
      query.clear();
    });
  }

  void select(DateTime d) {
    if (d.year < 1900 || d.year > 2199) {
      return;
    }
    setState(() => day = d);
    if (scroll.hasClients) {
      scroll.jumpTo(0);
    }
  }

  void shift(int n, {bool month = false}) {
    if (!month) {
      select(addDays(day, n * 7));
      return;
    }
    final end = DateTime(day.year, day.month + n + 1, 0);
    select(DateTime(end.year, end.month, day.day.clamp(1, end.day)));
  }

  Future<void> edit([Entry? e]) async {
    final result = await showDialog<List<Entry>>(
      context: context,
      builder: (_) => Editor(p, day, original: e, category: filter),
    );
    if (!mounted || result == null) {
      return;
    }
    if (result.isEmpty && e != null) {
      p.put([e.change(deleted: true)]);
      message(context, '日程已删除', undo: () => p.put([e]));
    } else {
      p.put(result);
      if (page != 2 || e == null) {
        if (page > 1) {
          jump(0);
        }
        if (filter != result.first.category) {
          filter = null;
        }
        select(result.first.day);
      }
      if (result.first.alert != AlertMode.off && !result.first.done) {
        await p.reminders.pending;
        if (!mounted || p.storageError != null) return;
        final upcoming = result.where(
          (e) => e.alertAt!.isAfter(DateTime.now()),
        );
        final next = upcoming.firstOrNull?.alertAt;
        final info = !p.remindersOn
            ? '本机提醒已关闭'
            : p.reminders.error ??
                  (!p.reminders.notifications
                      ? '请在设置中开启系统通知'
                      : next == null
                      ? '提醒时间已过，不会补响'
                      : '下次提醒 ${next.month}/${next.day} ${clock(next.hour * 60 + next.minute)}${p.reminders.exact ? '' : '（可能延迟）'}');
        message(
          context,
          '已保存${result.length > 1 ? ' ${result.length} 条日程' : ''} · $info',
        );
      } else if (result.length > 1) {
        message(context, '已创建 ${result.length} 条日程');
      }
    }
  }

  void toggle(Entry e) => p.put([e.change(done: !e.done)]);
  Widget arrows(bool month) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final n in [-1, 1])
        IconButton(
          tooltip: '${n < 0 ? "上" : "下"}${month ? "月" : "周"}',
          onPressed: () => shift(n, month: month),
          icon: Icon(
            n < 0 ? Icons.chevron_left_rounded : Icons.chevron_right_rounded,
          ),
        ),
    ],
  );
  Widget navIcon(int i, {double? size}) {
    final icon = Icon(icons[i], size: size);
    if (i != 3) return icon;
    return ListenableBuilder(
      listenable: p.releases,
      builder: (c, _) =>
          Badge(isLabelVisible: p.releases.available != null, child: icon),
    );
  }

  Widget sidebar(BuildContext c) => Container(
    width: 202,
    decoration: BoxDecoration(
      color: c.panelColor,
      border: Border(right: BorderSide(color: c.line)),
    ),
    child: Column(
      children: [
        Expanded(
          child: ListView(
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              gap(23),
              FilledButton.icon(
                onPressed: edit,
                icon: const Icon(Icons.add_rounded),
                label: Text('新建日程', style: type(15)),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              ),
              gap(20),
              for (int i = 0; i < 4; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Material(
                    color: Colors.transparent,
                    child: ListTile(
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(borderRadius: radius(15)),
                      selected: page == i,
                      selectedTileColor: c.mint,
                      selectedColor: c.green,
                      textColor: c.muted,
                      iconColor: c.muted,
                      leading: navIcon(i, size: 22),
                      onTap: () => jump(i),
                      title: Text(labels[i], style: type(15)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: () => jump(3),
          icon: Icon(
            p.syncError != null
                ? Icons.cloud_off_outlined
                : p.config == null
                ? Icons.devices_rounded
                : Icons.cloud_outlined,
            size: 18,
          ),
          label: Text(cloudState(p), style: type(12)),
        ),
        gap(18),
      ],
    ),
  );
  Widget categoriesCard(BuildContext c, List<Entry> items) => panel(
    c,
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('当日分类', style: type(16)),
            const Spacer(),
            TextButton(
              onPressed: () => setState(() => filter = null),
              child: const Text('全部'),
            ),
          ],
        ),
        for (int i = 0; i < categories.length; i++)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 10),
            dense: true,
            visualDensity: VisualDensity.compact,
            shape: RoundedRectangleBorder(borderRadius: radius(12)),
            selectedTileColor: c.mint,
            selected: filter == i,
            onTap: () => setState(() => filter = filter == i ? null : i),
            title: categoryLabel(c, i),
            trailing: Text(
              '${items.where((e) => e.category == i).length}',
              style: type(14, color: c.muted),
            ),
          ),
      ],
    ),
    padding: 16,
  );
  Widget right(BuildContext c) => SizedBox(
    width: 294 + scrollGutter(c),
    child: ListView(
      primary: false,
      padding: EdgeInsets.only(right: scrollGutter(c)),
      children: [
        panel(
          c,
          Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('${day.year}年 ${day.month}月', style: type(16)),
                  ),
                  arrows(true),
                ],
              ),
              CalendarGrid(day, select, dates, compact: true),
            ],
          ),
          padding: 16,
        ),
        gap(),
        categoriesCard(c, dates[day] ?? []),
        gap(20),
      ],
    ),
  );
  Widget empty(BuildContext c, bool filtered) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 12),
    child: Column(
      children: [
        CustomPaint(size: const Size(186, 102), painter: Scene(c.dark)),
        gap(18),
        Text(filtered ? '没有匹配的日程' : '这一天还空着', style: type(18)),
        gap(10),
        TextButton.icon(
          onPressed: filtered ? () => jump(page) : edit,
          icon: Icon(
            filtered ? Icons.refresh_rounded : Icons.add_rounded,
            size: 18,
          ),
          label: Text(filtered ? '清除筛选' : '添加第一项安排'),
        ),
      ],
    ),
  );
  Widget chips(BuildContext c) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (int i = -1; i < categories.length; i++)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ChoiceChip(
              showCheckmark: false,
              labelStyle: type(13),
              padding: const EdgeInsets.symmetric(horizontal: 3),
              labelPadding: const EdgeInsets.symmetric(horizontal: 3),
              selectedColor: c.mint,
              side: BorderSide(color: c.line),
              label: i < 0 ? const Text('全部') : categoryLabel(c, i),
              selected: (filter ?? -1) == i,
              onSelected: (_) =>
                  setState(() => filter = (filter == i || i < 0) ? null : i),
            ),
          ),
      ],
    ),
  );
  Widget header(BuildContext c, bool desktop) {
    final date = page <= 1;
    final title = switch (page) {
      0 => day == today ? '今天' : '${day.month}月${day.day}日',
      1 => '${day.month}月',
      2 => '全部记录',
      _ => '设置',
    };
    return Padding(
      padding: EdgeInsets.only(right: scrollGutter(c), bottom: 20),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (date)
                  Text(
                    page == 0
                        ? '${day.year}年 ${dateLabel(day)}'
                        : '${day.year} 年',
                    style: type(13, color: c.muted),
                  ),
                gap(3),
                Text(
                  title,
                  style: type(desktop ? 27 : 24, weight: FontWeight.w700),
                ),
              ],
            ),
          ),
          if (date) ...[
            if (day != today)
              IconButton(
                tooltip: "回到今天",
                icon: const Icon(Icons.today_rounded),
                onPressed: () => select(today),
              )
            else if (desktop)
              TextButton(
                onPressed: () => select(today),
                child: const Text('今天'),
              ),
            if (desktop && page == 0 && p.board.windows)
              IconButton(
                tooltip: p.board.enabled ? '取消固定桌面待办' : '固定待办到桌面',
                onPressed: () => p.board.configure(pin: !p.board.enabled),
                icon: Icon(
                  p.board.enabled
                      ? Icons.push_pin_rounded
                      : Icons.push_pin_outlined,
                  color: p.board.enabled ? c.green : null,
                  size: 21,
                ),
              ),
            arrows(page == 1),
            if (desktop)
              IconButton(
                tooltip: '搜索日程',
                onPressed: () => jump(2),
                icon: const Icon(Icons.search_rounded),
              ),
          ] else if (page == 2)
            IconButton(
              tooltip: '清除筛选',
              onPressed: () => jump(2),
              icon: const Icon(Icons.refresh_rounded),
            ),
          if (!desktop && page != 3)
            IconButton.filled(
              tooltip: '新建日程',
              onPressed: edit,
              icon: const Icon(Icons.add_rounded),
            ),
        ],
      ),
    );
  }

  Widget agenda(BuildContext c, bool wide) {
    final items = (dates[day] ?? [])
        .where((e) => filter == null || e.category == filter)
        .toList();
    final count = items.where((e) => e.done).length;
    return ListView.builder(
      controller: scroll,
      padding: EdgeInsets.only(right: scrollGutter(c), bottom: 12),
      itemCount: 2 + (items.isEmpty ? 1 : items.length),
      itemBuilder: (_, i) {
        if (i == 0) {
          return panel(
            c,
            GestureDetector(
              onHorizontalDragEnd: (details) {
                final v = details.primaryVelocity ?? 0;
                if (v.abs() > 120) {
                  shift(v < 0 ? 1 : -1, month: page == 1);
                }
              },
              child: CalendarGrid(day, select, dates, week: page == 0),
            ),
            padding: 8,
          );
        }
        if (i == 1) {
          return Column(
            children: [
              if (!wide) ...[gap(12), chips(c)],
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Row(
                  children: [
                    Text(page == 0 ? '当日安排' : dateLabel(day), style: type(18)),
                    gap(10),
                    if (filter != null) dot(c.accent(filter!)),
                    const Spacer(),
                    if (items.isNotEmpty) ...[
                      SizedBox.square(
                        dimension: 17,
                        child: CircularProgressIndicator(
                          value: count / items.length,
                          strokeWidth: 3,
                          backgroundColor: c.line,
                          strokeCap: StrokeCap.round,
                        ),
                      ),
                      gap(9),
                      Text(
                        '已完成 $count / ${items.length}',
                        style: type(13, color: c.muted),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        }
        if (items.isEmpty) {
          return empty(c, filter != null);
        }
        final e = items[i - 2];
        return EntryTile(
          e,
          () => edit(e),
          () => toggle(e),
          key: ValueKey(e.id),
        );
      },
    );
  }

  Widget history(BuildContext c) {
    final q = query.text.toLowerCase().trim();
    final list =
        p.entries
            .where(
              (e) =>
                  (filter == null || filter == e.category) &&
                  (status == 0 || e.done == (status == 2)) &&
                  '${e.title} ${e.note} ${dayKey(e.day)}'
                      .toLowerCase()
                      .contains(q),
            )
            .toList()
          ..sort(
            (a, b) =>
                a.day == b.day ? Entry.compare(a, b) : b.day.compareTo(a.day),
          );
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.only(right: scrollGutter(c)),
          child: TextField(
            controller: query,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              fillColor: c.colors.surface,
              hintText: '搜索标题、备注或日期',
              prefixIcon: const Icon(Icons.search_rounded),
            ),
          ),
        ),
        gap(10),
        Expanded(
          child: ListView.builder(
            controller: scroll,
            padding: EdgeInsets.only(right: scrollGutter(c), bottom: 12),
            itemCount: 1 + (list.isEmpty ? 1 : list.length),
            itemBuilder: (_, index) {
              if (index == 0) {
                return Column(
                  children: [
                    Align(alignment: Alignment.centerLeft, child: chips(c)),
                    gap(8),
                    Row(
                      children: [
                        for (int i = 0; i < 3; i++)
                          TextButton(
                            onPressed: () => setState(() => status = i),
                            child: Text(
                              ['全部', '待办', '已完成'][i],
                              style: type(
                                14,
                                color: status == i ? c.green : c.muted,
                                weight: status == i
                                    ? FontWeight.w800
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        const Spacer(),
                        Text(
                          '${list.length} 项',
                          style: type(12, color: c.muted),
                        ),
                      ],
                    ),
                  ],
                );
              }
              if (list.isEmpty) {
                return empty(c, p.entries.isNotEmpty);
              }
              final i = index - 1;
              final e = list[i];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (i == 0 || e.day != list[i - 1].day)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        '${e.day.year}年 ${dateLabel(e.day)}',
                        style: type(15),
                      ),
                    ),
                  EntryTile(e, () => edit(e), () => toggle(e)),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    final width = MediaQuery.sizeOf(c).width;
    final desktop = width >= 790;
    final wide = width >= 1060 && page == 0;
    dates = {};
    for (final e in p.entries) {
      (dates[e.day] ??= []).add(e);
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): edit,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            jump(2),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          bottomNavigationBar: desktop
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  child: ClipRRect(
                    borderRadius: radius(25),
                    child: NavigationBar(
                      selectedIndex: page,
                      onDestinationSelected: jump,
                      destinations: [
                        for (int i = 0; i < 4; i++)
                          NavigationDestination(
                            icon: navIcon(i),
                            label: labels[i],
                          ),
                      ],
                    ),
                  ),
                ),
          body: SafeArea(
            child: Row(
              children: [
                if (desktop) sidebar(c),
                Expanded(
                  child: Center(
                    child: Container(
                      constraints: BoxConstraints(maxWidth: wide ? 1250 : 850),
                      padding: EdgeInsets.fromLTRB(
                        desktop ? 30 : 16,
                        desktop ? 20 : 14,
                        (desktop ? 30 : 16) - scrollGutter(c),
                        desktop ? 16 : 8,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              children: [
                                if (p.storageError != null)
                                  TextButton(
                                    onPressed: p.retrySave,
                                    child: Text(
                                      '${p.storageError} 点击重试',
                                      style: TextStyle(color: c.colors.error),
                                    ),
                                  ),
                                header(c, desktop),
                                Expanded(
                                  child: KeyedSubtree(
                                    key: ValueKey(page),
                                    child: switch (page) {
                                      2 => history(c),
                                      3 => Settings(p),
                                      _ => agenda(c, wide),
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (wide) ...[gap(26 - scrollGutter(c)), right(c)],
                        ],
                      ),
                    ),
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
