import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// 附件（照片）存储：每个附件是 [directory] 下的一个文件，以 uid 命名。
class AttachmentStore {
  AttachmentStore(this.directory);

  final Directory directory;

  File file(String uid) => File(p.join(directory.path, '$uid.bin'));

  /// 先写临时文件再重命名，中途退出也不会留下半个附件。
  Future<String> save(Uint8List bytes, {String? uid}) async {
    final id = uid ?? const Uuid().v4();
    await directory.create(recursive: true);
    final tmp = File('${file(id).path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file(id).path);
    return id;
  }

  Future<Uint8List> read(String uid) => file(uid).readAsBytes();

  Future<bool> exists(String uid) => file(uid).exists();

  Future<void> delete(String uid) async {
    final f = file(uid);
    if (await f.exists()) await f.delete();
  }

  /// 删除数据库中已不存在的孤立文件。
  Future<int> removeOrphans(Set<String> knownUids) async {
    if (!await directory.exists()) return 0;
    var removed = 0;
    await for (final f in directory.list()) {
      if (f is! File) continue;
      final name = p.basename(f.path);
      if (name.endsWith('.tmp')) {
        await f.delete();
        continue;
      }
      if (!name.endsWith('.bin')) continue;
      final uid = name.substring(0, name.length - 4);
      if (!knownUids.contains(uid)) {
        await f.delete();
        removed++;
      }
    }
    return removed;
  }
}
