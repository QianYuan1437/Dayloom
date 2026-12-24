import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'entry.dart';
import 'planner.dart';
import 'oss.dart';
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

class Settings extends StatelessWidget {
  final Planner p;
  const Settings(this.p, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = context;
    final cfg = p.config;
    return ListView(
      children: [
        panel(
          c,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: c.mint,
                    child: Icon(Icons.cloud_outlined, color: c.green),
                  ),
                  gap(12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('阿里云 OSS', style: type(18)),
                        Text(cloudState(p), style: type(13, color: c.muted)),
                      ],
                    ),
                  ),
                  if (p.busy)
                    const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              gap(),
              if (cfg != null)
                SelectableText(
                  '${cfg.bucket}  /  ${cfg.prefix}   ·   ${cfg.region}',
                ),
              if (p.syncError != null)
                Text(p.syncError!, style: TextStyle(color: c.colors.error)),
              if (cfg == null)
                Text(
                  '在每台设备上连接同一私有桶和目录，即可合并日程。未连接时，所有操作都保存在本机。',
                  style: TextStyle(height: 1.65, color: c.muted),
                ),
              if (cfg != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动同步'),
                  subtitle: const Text('启动、回到前台、修改后和运行期间每 5 分钟同步。'),
                  value: p.automatic,
                  onChanged: (v) => p.preferences(auto: v),
                ),
              gap(),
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
                  FilledButton.tonal(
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
            ],
          ),
        ),
        gap(),
        panel(
          c,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('外观', style: type(18)),
              gap(10),
              Wrap(
                spacing: 8,
                children: [
                  for (final m in ThemeMode.values)
                    ChoiceChip(
                      label: Text(['跟随系统', '浅色', '深色'][m.index]),
                      selected: m == p.mode,
                      onSelected: (_) => p.preferences(theme: m),
                    ),
                ],
              ),
            ],
          ),
        ),
        gap(),
        panel(
          c,
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('日织 Dayloom  1.0.0', style: type(17)),
              gap(10),
              SelectableText(
                '本机共 ${p.entries.length} 条日程。时间按当地钟表显示，跨时区不换算。\n\n本机数据目录\n${p.directory?.path ?? "测试模式"}',
                style: TextStyle(color: c.muted, height: 1.5),
              ),
              gap(),
              TextButton(
                onPressed: () => showLicensePage(
                  context: c,
                  applicationName: 'Dayloom',
                  applicationVersion: '1.0.0',
                ),
                child: const Text('开源许可'),
              ),
            ],
          ),
        ),
        gap(90),
      ],
    );
  }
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
    widget.c?.prefix ?? 'dayloom',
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
                      'dayloom',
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
