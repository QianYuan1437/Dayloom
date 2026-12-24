import 'dart:math';

const categories = ['工作', '生活', '学习', '运动', '其他'];
const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
String two(int n) => n.toString().padLeft(2, '0');
String clock(int minutes) => '${two(minutes ~/ 60)}:${two(minutes % 60)}';
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
String dayKey(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
String dateLabel(DateTime d) =>
    '${d.month}月${d.day}日 周${weekdays[d.weekday - 1]}';
final _random = Random.secure();
String uniqueId() => List.generate(
  16,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

class Entry {
  final String id, title, note;
  final DateTime day;
  final int start, end, category, modified;
  final bool done, deleted;
  bool get allDay => start == -1;
  const Entry({
    required this.id,
    required this.title,
    required this.day,
    this.start = -1,
    this.end = -1,
    this.category = 0,
    this.note = '',
    this.modified = 0,
    this.done = false,
    this.deleted = false,
  });

  Entry change({
    int? modified,
    bool? done,
    bool? deleted,
    DateTime? day,
    String? id,
  }) => Entry(
    id: id ?? this.id,
    day: day ?? this.day,
    title: title,
    note: note,
    start: start,
    end: end,
    category: category,
    modified: modified ?? this.modified,
    done: done ?? this.done,
    deleted: deleted ?? this.deleted,
  );

  bool overlaps(Entry other) =>
      id != other.id &&
      !deleted &&
      !other.deleted &&
      day == other.day &&
      !allDay &&
      !other.allDay &&
      end > other.start &&
      start < other.end;
  Map<String, dynamic> toJson() => {
    'id': id,
    'modified': modified,
    'deleted': deleted,
    if (!deleted) ...{
      'title': title,
      'day': dayKey(day),
      'start': start,
      'end': end,
      'category': category,
      'note': note,
      'done': done,
    },
  };
  factory Entry.fromJson(Map<String, dynamic> row) {
    final id = row['id'] as String;
    final modified = row['modified'] as int;
    if (id.isEmpty || modified < 0 || modified > 8640000000000000000) {
      throw const FormatException();
    }
    if (row['deleted'] as bool) {
      return Entry(
        id: id,
        title: '',
        day: DateTime(2000),
        modified: modified,
        deleted: true,
      );
    }
    final e = Entry(
      id: id,
      modified: modified,
      title: row['title'] as String,
      day: DateTime.parse(row['day'] as String),
      start: row['start'] as int,
      end: row['end'] as int,
      category: row['category'] as int,
      note: row['note'] as String,
      done: row['done'] as bool,
    );
    if (e.title.trim().isEmpty ||
        dayKey(e.day) != row['day'] ||
        e.day.year < 1900 ||
        e.day.year > 2199 ||
        e.category < 0 ||
        e.category >= categories.length ||
        (e.allDay
            ? e.end != -1
            : e.start < 0 || e.end <= e.start || e.end >= 1440)) {
      throw const FormatException();
    }
    return e;
  }
  static int compare(Entry a, Entry b) {
    final d = a.day.compareTo(b.day);
    if (d != 0) {
      return d;
    }
    final t = a.start.compareTo(b.start);
    return t == 0 ? a.title.compareTo(b.title) : t;
  }
}
