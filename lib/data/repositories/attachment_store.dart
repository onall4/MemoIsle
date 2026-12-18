import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/crypto/aead.dart';
import '../../core/crypto/bytes.dart';

/// 附件（照片）加密存储：每个文件独立随机 nonce，附件 uid 作为附加数据，
/// 防止把一个附件的密文替换成另一个。
class AttachmentStore {
  AttachmentStore(this.directory, Uint8List fileKey) : _key = Uint8List.fromList(fileKey);

  final Directory directory;
  final Uint8List _key;

  /// 解密后的 LRU 缓存，避免滚动列表时反复解密。
  final _cache = <String, Uint8List>{};
  int _cacheBytes = 0;
  static const _cacheLimit = 40 * 1024 * 1024;

  File _file(String uid) => File(p.join(directory.path, '$uid.bin'));

  List<int> _aad(String uid) => Bytes.utf8Bytes('MemoIsle/attachment/$uid');

  Future<String> save(Uint8List bytes, {String? uid}) async {
    final id = uid ?? const Uuid().v4();
    await directory.create(recursive: true);
    final sealed = await Aead.sealInBackground(_key, bytes, aad: _aad(id));
    final tmp = File('${_file(id).path}.tmp');
    await tmp.writeAsBytes(sealed, flush: true);
    await tmp.rename(_file(id).path);
    _put(id, bytes);
    return id;
  }

  Future<Uint8List> read(String uid) async {
    final cached = _cache.remove(uid);
    if (cached != null) {
      _cache[uid] = cached; // 移到最近使用
      return cached;
    }
    final sealed = await _file(uid).readAsBytes();
    final clear = await Aead.openInBackground(_key, sealed, aad: _aad(uid));
    _put(uid, clear);
    return clear;
  }

  Future<bool> exists(String uid) => _file(uid).exists();

  Future<void> delete(String uid) async {
    final cached = _cache.remove(uid);
    if (cached != null) _cacheBytes -= cached.length;
    final f = _file(uid);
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

  Future<int> totalBytes() async {
    if (!await directory.exists()) return 0;
    var total = 0;
    await for (final f in directory.list()) {
      if (f is File) total += await f.length();
    }
    return total;
  }

  void _put(String uid, Uint8List bytes) {
    if (bytes.length > _cacheLimit ~/ 4) return;
    _cache[uid] = bytes;
    _cacheBytes += bytes.length;
    while (_cacheBytes > _cacheLimit && _cache.isNotEmpty) {
      final oldest = _cache.keys.first;
      _cacheBytes -= _cache.remove(oldest)!.length;
    }
  }

  void dispose() {
    _cache.clear();
    _cacheBytes = 0;
    Bytes.wipe(_key);
  }
}
