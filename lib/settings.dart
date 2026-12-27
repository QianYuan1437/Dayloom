import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'desktop.dart';
import 'updates.dart';
import 'android_sync.dart';
import 'appearance.dart';
import 'entry.dart';
import 'planner.dart';
import 'reminder_controls.dart';
import 'reminders.dart';
import 'oss.dart';
import 'scroll.dart';
import 'style.dart';

String cloudState(Planner p) {
  if (p.busy) {
    return '正在同步…';
  }
  if (p.syncError != null) {
    return '同步遇到问题';
  }
  if (p.config == null) {
    return '仅本机保存';
  }
  if (p.pending || p.lastSync == null) {
    return '等待同步';
  }
  final d = p.lastSync!.toLocal();
  return '已同步 · ${d.month}/${d.day} ${two(d.hour)}:${two(d.minute)}';
}

class _SettingSwitch extends StatelessWidget {
  const _SettingSwitch({
    required this.title,
    required this.help,
    required this.value,
    required this.onChanged,
  });

  final String title, help;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: help,
    child: SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      visualDensity: VisualDensity.standard,
      shape: RoundedRectangleBorder(borderRadius: radius(12)),
      title: Text(title, style: type(15)),
      value: value,
      onChanged: onChanged,
    ),
  );
}

class Settings extends StatelessWidget {
  final Planner p;
  const Settings(this.p, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = context;
    final cfg = p.config;
    final compact = MediaQuery.sizeOf(c).width < 600;
    Widget section(IconData icon, String title, List<Widget> rows) => panel(
      c,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  borderRadius: radius(12),
                  color: c.mint,
                ),
                child: Icon(icon, size: 20, color: c.green),
              ),
              gap(11),
              Expanded(child: Text(title, style: type(17))),
            ],
          ),
          gap(12),
          ...rows,
        ],
      ),
      padding: compact ? 16 : 20,
    );
    Widget setting(String label, Widget control, {double width = 200}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: LayoutBuilder(
            builder: (context, box) {
              final caption = Text(label, style: type(15));
              if (box.maxWidth < width + 112 ||
                  MediaQuery.textScalerOf(context).scale(14) > 18) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [caption, gap(7), control],
                );
              }
              return Row(
                children: [
                  Expanded(child: caption),
                  gap(12),
                  SizedBox(width: width, child: control),
                ],
              );
            },
          ),
        );
    final appearance = section(Icons.palette_outlined, '外观', [
      setting(
        '显示模式',
        RoundedChoice<ThemeMode>(
          label: '显示模式',
          value: p.mode,
          options: const {
            ThemeMode.system: '跟随系统',
            ThemeMode.light: '浅色',
            ThemeMode.dark: '深色',
          },
          onSelected: (mode) => p.preferences(theme: mode),
        ),
        width: compact ? 164 : 218,
      ),
      gap(10),
      Text('主题色', style: type(15)),
      gap(10),
      LayoutBuilder(
        builder: (context, box) {
          final count = box.maxWidth >= 600
              ? 8
              : box.maxWidth >= 254
              ? 4
              : 2;
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (int i = 0; i < palettes.length; i++)
                SizedBox(
                  width: (box.maxWidth - 8 * (count - 1)) / count,
                  child: Semantics(
                    selected: i == p.accentIndex,
                    button: true,
                    label: palettes[i].$1,
                    child: Tooltip(
                      message: palettes[i].$1,
                      child: Material(
                        color: palettes[i].$2.withValues(
                          alpha: c.dark ? .22 : .10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: radius(14),
                          side: BorderSide(
                            color: i == p.accentIndex
                                ? c.green
                                : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: radius(14),
                          onTap: () => p.preferences(accent: i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            child: Column(
                              children: [
                                CircleAvatar(
                                  radius: 12,
                                  backgroundColor: palettes[i].$2,
                                  child: i == p.accentIndex
                                      ? const Icon(
                                          Icons.check_rounded,
                                          size: 17,
                                          color: Colors.white,
                                        )
                                      : null,
                                ),
                                gap(4),
                                Text(palettes[i].$1, style: type(12)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      AppearanceSettings(p),
    ]);
    final startup = section(
      Icons.rocket_launch_outlined,
      Desktop.supported ? '启动与窗口' : '启动设置',
      [
        setting(
          '默认页面',
          RoundedChoice<int>(
            label: '默认页面',
            value: p.startPage,
            options: const {0: '日程', 1: '月历', 2: '记录'},
            onSelected: (i) => p.preferences(page: i),
          ),
          width: compact ? 164 : 218,
        ),
        if (Desktop.supported) ...[
          setting(
            '启动窗口尺寸',
            RoundedChoice<WindowPreset>(
              label: '启动窗口尺寸',
              value: p.preset,
              options: {
                for (final option in WindowPreset.values)
                  option: option.description,
              },
              onSelected: (v) => p.preferences(window: v),
            ),
            width: 218,
          ),
          gap(8),
          Divider(height: 1, color: c.line),
          _SettingSwitch(
            title: '关闭窗口时最小化到托盘',
            help: Platform.isLinux
                ? '无托盘时最小化到任务栏，关闭此选项可直接退出'
                : '从托盘菜单可重新打开或退出 Dayloom',
            value: p.closeToTray,
            onChanged: (v) => p.preferences(tray: v),
          ),
          const StartupSwitch(),
        ],
      ],
    );
    final board = p.board;
    final widgetPanel = section(Icons.widgets_outlined, '桌面待办', [
      if (board.windows)
        _SettingSwitch(
          title: '固定待办到桌面',
          help: '拖动标题调整位置，拖动右下角调整大小。收起到托盘后仍会显示，完全退出后隐藏。',
          value: board.enabled,
          onChanged: (v) => board.configure(pin: v),
        ),
      setting(
        '显示范围',
        RoundedChoice<int>(
          label: '显示范围',
          value: board.days,
          options: const {1: '仅今天', 7: '今起 7 天'},
          onSelected: (v) => board.configure(range: v),
        ),
        width: compact ? 164 : 218,
      ),
      setting('卡片不透明度', _BoardSlider(board), width: compact ? 204 : 284),
      if (board.windows) ...[
        _SettingSwitch(
          title: '锁定位置和大小',
          help: '锁定后禁止移动和缩放，仍可勾选、翻页和新建日程。',
          value: board.locked,
          onChanged: (v) => board.configure(lock: v),
        ),
        setting(
          '字体大小',
          _BoardSlider(board, font: true),
          width: compact ? 204 : 284,
        ),
        setting('文字颜色', _BoardColor(board), width: compact ? 164 : 218),
      ],
      ListenableBuilder(
        listenable: board,
        builder: (c, _) => Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (board.android)
              FilledButton.tonalIcon(
                icon: Icon(
                  board.pinned
                      ? Icons.widgets_outlined
                      : Icons.add_to_home_screen_rounded,
                  size: 18,
                ),
                label: Text(board.pinned ? '已添加 · 再添加' : '添加到主屏'),
                onPressed: () async {
                  final requested = await board.requestPin();
                  if (!requested && c.mounted) {
                    message(c, '请长按主屏空白处，进入「小组件」，找到 Dayloom 并拖到主屏。');
                  }
                },
              ),
            if (board.windows && board.enabled && !board.locked)
              TextButton.icon(
                onPressed: board.resetPosition,
                icon: const Icon(Icons.center_focus_strong_rounded, size: 18),
                label: const Text('重置位置和大小'),
              ),
            if (board.error != null) ...[
              Text(board.error!, style: type(13, color: c.colors.error)),
              TextButton(
                onPressed: () => board.update(force: true),
                child: const Text('重试'),
              ),
            ],
          ],
        ),
      ),
    ]);
    final alerts = section(Icons.alarm_rounded, '日程提醒', [
      _SettingSwitch(
        title: '允许本机提醒',
        help: Desktop.supported
            ? '仅对设置了提醒的日程生效。请保持 Dayloom 运行或收起到托盘，退出后无法提醒。'
            : '可在每条日程中选择通知或闹钟。关闭此开关仅影响本机。',
        value: p.remindersOn,
        onChanged: (on) async {
          p.preferences(remindersOn: on);
          if (on) await p.reminders.request();
        },
      ),
      if (p.remindersOn) ...[
        setting(
          '稍后提醒间隔',
          RoundedChoice<int>(
            label: '稍后提醒间隔',
            value: p.reminders.snoozeMinutes,
            options: snoozeOptions,
            onSelected: (v) => p.preferences(snoozeMinutes: v),
          ),
          width: compact ? 150 : 218,
        ),
        setting(
          '闹钟铃声',
          ListenableBuilder(
            listenable: p.reminders,
            builder: (context, _) => Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: p.reminders.ringtone,
                    child: OutlinedButton(
                      onPressed: p.reminders.pickRingtone,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.music_note_rounded,
                            size: 17,
                            color: c.green,
                          ),
                          gap(6),
                          Expanded(
                            child: Text(
                              p.reminders.ringtone,
                              style: type(14),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
                if (p.reminders.customRingtone)
                  IconButton(
                    onPressed: p.reminders.resetRingtone,
                    tooltip: '恢复系统默认铃声',
                    icon: const Icon(Icons.restore_rounded),
                  ),
              ],
            ),
          ),
          width: compact ? 194 : 246,
        ),
        setting('测试闹钟', AlarmTestButtons(p), width: compact ? 212 : 246),
        ReminderAccess(p),
      ],
    ]);
    final cloud = section(Icons.cloud_outlined, '阿里云 OSS', [
      Row(
        children: [
          if (p.busy)
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            dot(
              p.syncError != null
                  ? c.colors.error
                  : cfg == null
                  ? c.muted
                  : c.green,
            ),
          gap(8),
          Expanded(
            child: Text(cloudState(p), style: type(14, color: c.muted)),
          ),
        ],
      ),
      if (cfg != null) ...[
        gap(6),
        SelectableText('${cfg.bucket}  /  ${cfg.prefix}   ·   ${cfg.region}'),
      ],
      if (p.syncError != null)
        Text(p.syncError!, style: TextStyle(color: c.colors.error)),
      if (cfg != null) ...[
        _SettingSwitch(
          title: '自动同步',
          help: '启动、恢复前台和修改日程后同步',
          value: p.automatic,
          onChanged: (v) => p.preferences(auto: v),
        ),
        if (p.automatic) ...[
          _SettingSwitch(
            title: '后台自动同步',
            help: Platform.isAndroid
                ? '联网后由系统调度，最短间隔 15 分钟，省电模式下可能延后。'
                : '最小化或收起到托盘后，仍按设定间隔同步',
            value: p.background,
            onChanged: (v) => p.preferences(background: v),
          ),
          if (Platform.isAndroid)
            ValueListenableBuilder<String?>(
              valueListenable: AndroidSync.error,
              builder: (_, error, _) => error == null
                  ? const SizedBox.shrink()
                  : Text(error, style: TextStyle(color: c.colors.error)),
            ),
          setting(
            '定时同步间隔',
            RoundedChoice<int>(
              label: '定时同步间隔',
              value: p.syncMinutes,
              options: const {5: '5 分钟', 15: '15 分钟', 30: '30 分钟', 60: '1 小时'},
              onSelected: (v) => p.preferences(minutes: v),
            ),
            width: compact ? 164 : 218,
          ),
        ],
      ],
      gap(12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (cfg != null)
            FilledButton.icon(
              onPressed: p.busy ? null : p.sync,
              icon: const Icon(Icons.sync_rounded),
              label: const Text('立即同步'),
            ),
          Tooltip(
            message: cfg == null ? '连接私有存储桶，在不同设备间同步日程。' : '修改本机使用的存储桶、同步目录或密钥',
            child: FilledButton.tonal(
              onPressed: p.busy
                  ? null
                  : () async {
                      final next = await showDialog<OssConfig>(
                        context: c,
                        builder: (_) => ConnectionForm(cfg),
                      );
                      if (next != null && await p.configure(next)) {
                        await p.sync();
                      }
                    },
              child: Text(cfg == null ? '连接 OSS' : '修改配置'),
            ),
          ),
          if (cfg != null)
            TextButton(
              onPressed: p.busy
                  ? null
                  : () async {
                      if (await confirm(
                        c,
                        '断开同步',
                        '清除本机的连接凭证，保留本地和云端全部日程。',
                        '断开',
                      )) {
                        await p.configure(null);
                      }
                    },
              child: const Text('断开连接'),
            ),
        ],
      ),
    ]);
    final updates = section(Icons.system_update_alt_rounded, '版本与更新', [
      if (Desktop.supported)
        _SettingSwitch(
          title: '自动检查更新',
          help: '启动时和运行期间每天检查正式版，GitHub 不可用时自动切换备用源',
          value: p.autoUpdate,
          onChanged: (v) => p.preferences(updates: v),
        ),
      Row(
        children: [
          Image.asset(iconAsset(p), width: 32),
          gap(10),
          Expanded(child: Text('Dayloom  $appVersion', style: type(15))),
          TextButton(
            onPressed: () => showLicensePage(
              context: c,
              applicationName: 'Dayloom',
              applicationVersion: appVersion,
            ),
            child: const Text('开源许可'),
          ),
        ],
      ),
      gap(8),
      ListenableBuilder(
        listenable: p.releases,
        builder: (context, _) {
          final r = p.releases;
          final last = r.lastCheck;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (r.error != null)
                SelectableText(
                  r.error!,
                  style: TextStyle(color: c.colors.error),
                ),
              if (last != null &&
                  r.error == null &&
                  r.source != ReleaseSource.github)
                Text(
                  '备用源 · ${r.source!.label} · ${r.checkedTag}（可能有缓存）',
                  style: type(13, color: c.muted),
                ),
              if (r.available != null)
                Text('发现新版本 ${r.available}', style: type(14, color: c.green))
              else if (last != null &&
                  r.error == null &&
                  r.source == ReleaseSource.github)
                Text(
                  '已是最新版本 · ${last.month}/${last.day} ${two(last.hour)}:${two(last.minute)}',
                  style: type(13, color: c.muted),
                ),
              gap(6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: r.busy ? null : r.check,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(r.busy ? '正在检查…' : '检查更新'),
                  ),
                  TextButton.icon(
                    onPressed: r.busy ? null : () => r.check(backupOnly: true),
                    icon: const Icon(Icons.alt_route_rounded, size: 18),
                    label: const Text('备用源检查'),
                  ),
                  if (r.available != null || r.error != null)
                    TextButton(onPressed: r.open, child: const Text('打开发布页')),
                ],
              ),
            ],
          );
        },
      ),
    ]);
    return SingleChildScrollView(
      padding: EdgeInsets.only(right: scrollGutter(c), bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          appearance,
          gap(14),
          startup,
          gap(14),
          alerts,
          gap(14),
          if (board.supported) ...[widgetPanel, gap(14)],
          cloud,
          gap(14),
          updates,
        ],
      ),
    );
  }
}

class _BoardColor extends StatelessWidget {
  const _BoardColor(this.board);
  final TodoBoard board;

  static String hex(int color) =>
      (color & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase();

  @override
  Widget build(BuildContext context) {
    final color = board.textColor;
    return OutlinedButton.icon(
      icon: color == 0
          ? const Icon(Icons.brightness_auto_outlined, size: 19)
          : DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color(color),
                border: Border.all(color: context.colors.outline),
              ),
              child: const SizedBox.square(dimension: 18),
            ),
      label: Text(color == 0 ? '跟随主题' : '#${hex(color)}'),
      onPressed: () async {
        final selected = await showDialog<int>(
          context: context,
          builder: (ctx) => _BoardColorDialog(color),
        );
        if (selected != null && context.mounted) {
          board.configure(color: selected);
        }
      },
    );
  }
}

class _BoardColorDialog extends StatefulWidget {
  const _BoardColorDialog(this.initial);
  final int initial;
  @override
  State<_BoardColorDialog> createState() => _BoardColorDialogState();
}

class _BoardColorDialogState extends State<_BoardColorDialog> {
  late final field = TextEditingController(
    text: widget.initial == 0 ? '' : _BoardColor.hex(widget.initial),
  );
  late int? selected = widget.initial;

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const swatches = {
      0: '跟随主题',
      0xffffffff: '白色',
      0xff000000: '黑色',
      0xffb7f6d8: '薄荷',
      0xffffdb96: '暖黄',
      0xffbadbff: '浅蓝',
      0xffffbfd1: '粉色',
      0xff14594d: '墨绿',
    };
    return AlertDialog(
      title: const Text('待办文字颜色'),
      scrollable: true,
      content: SizedBox(
        width: 310,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 8,
              children: [
                for (final e in swatches.entries)
                  Tooltip(
                    message: e.value,
                    child: Semantics(
                      button: true,
                      label: e.value,
                      selected: selected == e.key,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () {
                          field.text = e.key == 0 ? '' : _BoardColor.hex(e.key);
                          setState(() => selected = e.key);
                        },
                        child: Container(
                          width: 33,
                          height: 33,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: e.key == 0 ? null : Color(e.key),
                            border: Border.all(
                              width: selected == e.key ? 2.5 : 1,
                              color: selected == e.key
                                  ? context.green
                                  : context.colors.outlineVariant,
                            ),
                          ),
                          child: e.key == 0
                              ? const Icon(
                                  Icons.brightness_auto_outlined,
                                  size: 18,
                                )
                              : selected == e.key
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: Color(e.key).computeLuminance() > .4
                                      ? Colors.black
                                      : Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            gap(18),
            TextField(
              controller: field,
              decoration: InputDecoration(
                labelText: '自定义颜色',
                hintText: '跟随主题',
                prefixText: '#',
                errorText: selected == null ? '请输入 6 位十六进制颜色' : null,
                suffixIcon: selected == null || selected == 0
                    ? null
                    : Icon(Icons.circle, color: Color(selected!)),
              ),
              onChanged: (raw) {
                final v = raw.trim().replaceFirst(RegExp(r'^#'), '');
                setState(
                  () => selected = raw.trim().isEmpty
                      ? 0
                      : RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(v)
                      ? 0xff000000 | int.parse(v, radix: 16)
                      : null,
                );
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: selected == null
              ? null
              : () => Navigator.pop(context, selected),
          child: const Text('应用'),
        ),
      ],
    );
  }
}

class _BoardSlider extends StatefulWidget {
  const _BoardSlider(this.board, {this.font = false});
  final bool font;
  final TodoBoard board;
  @override
  State<_BoardSlider> createState() => _BoardSliderState();
}

class _BoardSliderState extends State<_BoardSlider> {
  int? dragging;
  @override
  Widget build(BuildContext context) {
    final board = widget.board;
    final font = widget.font;
    final current = dragging ?? (font ? board.fontSize : board.opacity);
    String format(int n) => font ? '$n px' : '$n%';
    return Row(
      children: [
        Expanded(
          child: Slider(
            min: font ? 12 : 0,
            max: font ? 22 : 100,
            divisions: font ? 10 : 100,
            value: current.toDouble(),
            label: format(current),
            semanticFormatterCallback: (v) => format(v.round()),
            onChanged: (v) => setState(() => dragging = v.round()),
            onChangeEnd: (v) {
              setState(() => dragging = null);
              if (font) {
                board.configure(size: v.round());
              } else {
                board.configure(percent: v.round());
              }
            },
          ),
        ),
        Text(format(current), style: type(14, color: context.green)),
      ],
    );
  }
}

class StartupSwitch extends StatefulWidget {
  const StartupSwitch({super.key});
  @override
  State<StartupSwitch> createState() => _StartupSwitchState();
}

class _StartupSwitchState extends State<StartupSwitch> {
  bool? enabled;
  bool saving = false, silent = true;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final result = await Startup.status();
      if (mounted) {
        setState(() {
          enabled = result.enabled;
          if (result.enabled) silent = result.silent;
        });
      }
    } catch (_) {
      if (mounted) message(context, '无法读取系统启动项');
    }
  }

  Future<void> update(bool value, {bool? quiet}) async {
    setState(() => saving = true);
    try {
      await Startup.set(value, silent: quiet ?? silent);
      if (mounted) {
        setState(() {
          enabled = value;
          silent = quiet ?? silent;
        });
      }
    } catch (_) {
      if (mounted) message(context, '修改开机自启失败，请检查系统权限');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _SettingSwitch(
        title: '开机自启',
        help: '登录系统时启动 Dayloom',
        value: enabled ?? false,
        onChanged: saving || enabled == null ? null : update,
      ),
      _SettingSwitch(
        title: '开机时静默启动',
        help: '自动启动时收起到托盘，手动打开时显示窗口',
        value: enabled == true && silent,
        onChanged: saving || enabled != true
            ? null
            : (v) => update(true, quiet: v),
      ),
    ],
  );
}

class ConnectionForm extends StatefulWidget {
  final OssConfig? c;
  const ConnectionForm(this.c, {super.key});
  @override
  State<ConnectionForm> createState() => _ConnectionFormState();
}

class _ConnectionFormState extends State<ConnectionForm> {
  late final fields = [
    widget.c?.bucket,
    widget.c?.region,
    widget.c?.prefix ?? 'Dayloom',
    widget.c?.accessKeyId,
    widget.c?.accessKeySecret,
  ].map((s) => TextEditingController(text: s)).toList();
  String? error;
  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> importBucket() async {
    try {
      final file = File(
        '${Platform.environment["APPDATA"]}/com.example/osssync/shared_preferences.json',
      );
      final prefs = jsonDecode(await file.readAsString());
      final buckets = (prefs['flutter.bucket_configs'] as List)
          .map((s) => jsonDecode(s) as RowData)
          .toList();
      if (buckets.isEmpty) {
        throw const FormatException();
      }
      if (!mounted) {
        return;
      }
      final b = await showDialog<RowData>(
        context: context,
        builder: (c) => SimpleDialog(
          title: const Text('选择 OSS Sync 存储桶'),
          children: [
            for (final b in buckets)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, b),
                child: Text('${b['bucketName']} · ${b['region']}'),
              ),
          ],
        ),
      );
      if (b != null && mounted) {
        fields[0].text = b['bucketName'];
        fields[1].text = b['region'];
        fields[3].clear();
        fields[4].clear();
        setState(() => error = null);
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = '未找到 OSS Sync 的已保存存储桶，请手动填写。');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 490),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('连接阿里云 OSS', style: type(22)),
              gap(10),
              Text(
                '使用私有桶和仅授权该目录的 RAM 密钥。凭证存入系统安全存储，日程以 JSON 明文保存到桶内。',
                style: TextStyle(color: c.muted, height: 1.55),
              ),
              if (Platform.isWindows)
                TextButton.icon(
                  onPressed: importBucket,
                  icon: const Icon(Icons.drive_folder_upload_outlined),
                  label: const Text('从 OSS Sync 选择桶和地域'),
                ),
              for (int i = 0; i < 5; i++) ...[
                gap(14),
                TextField(
                  controller: fields[i],
                  obscureText: i == 4,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: [
                      'Bucket 名称',
                      '地域 ID',
                      '专用目录',
                      'AccessKey ID',
                      'AccessKey Secret',
                    ][i],
                    hintText: [
                      'my-bucket',
                      'cn-hangzhou',
                      'Dayloom',
                      '',
                      '',
                    ][i],
                  ),
                ),
              ],
              gap(),
              const Text('保存后立即合并本机与所选目录的所有日程。同一条日程以最后修改为准，请确保设备时间准确。'),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(error!, style: TextStyle(color: c.colors.error)),
                ),
              gap(),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(c),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () {
                      final v = fields.map((f) => f.text.trim()).toList();
                      final next = OssConfig(
                        bucket: v[0],
                        region: v[1],
                        prefix: v[2],
                        accessKeyId: v[3],
                        accessKeySecret: v[4],
                      );
                      setState(() => error = next.validate());
                      if (error == null) {
                        Navigator.pop(c, next);
                      }
                    },
                    child: const Text('保存并同步'),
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
