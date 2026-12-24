import 'dart:io';

/// Keep the legacy file intact. Never switch to an older copy when a current
/// installation already has a calendar, even if it is temporarily read-only.
Future<Directory> chooseStorage(Directory install, Directory legacy) async {
  final data = Directory('${install.path}/UserData');
  if (await File('${data.path}/planner.json').exists()) return data;
  try {
    await data.create(recursive: true);
    final probe = await data.createTemp('.dayloom-write-');
    await probe.delete();
    return data;
  } on FileSystemException {
    return legacy;
  }
}

Future<void> migrateLegacy(Directory directory, Directory legacy) async {
  final source = File('${legacy.path}/planner.json');
  final target = File('${directory.path}/planner.json');
  if (await target.exists() || !await source.exists()) return;
  // Hold both locks while reading the pre-1.1 calendar.
  final lock = await File(
    '${legacy.path}/planner.lock',
  ).open(mode: FileMode.append);
  try {
    await lock.lock(FileLock.exclusive);
    if (await target.exists()) return;
    final temp = File('${target.path}.migrating');
    await temp.writeAsBytes(await source.readAsBytes(), flush: true);
    await temp.rename(target.path);
  } finally {
    await lock.close();
  }
}
