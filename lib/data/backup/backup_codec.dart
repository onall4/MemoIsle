import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hashlib/hashlib.dart' as hl;

import '../../core/crypto/aead.dart';
import '../../core/crypto/bytes.dart';
import '../../core/crypto/kdf.dart';
import '../../core/vault/vault_service.dart';

/// `.memoisle` 加密备份文件格式（v1）：
///
/// ```
/// "MEMOISLE-BACKUP\0"   16 字节魔数
/// u32 header 长度 + header JSON（仅 KDF 参数与盐，无任何内容信息）
/// 若干分块：u32 长度 + XChaCha20-Poly1305 密文
///   每块的附加数据 = SHA-256(文件头) ‖ u32 块序号
///   → 分块无法被替换、重排、跨文件拼接；最后一块是带总数的结束标记，截断可被发现。
/// ```
///
/// 分块写入让几百 MB 的照片备份也不必一次性载入内存。
abstract final class BackupFormat {
  static final magic = Uint8List.fromList([...'MEMOISLE-BACKUP'.codeUnits, 0]);
  static const version = 1;
  static const typeJson = 1;
  static const typeAttachment = 2;
  static const typeEnd = 0xFF;
  static const maxChunk = 256 * 1024 * 1024;
  static const extension = 'memoisle';
}

class BackupFormatException implements Exception {
  const BackupFormatException(this.message);
  final String message;
  @override
  String toString() => message;
}

Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);

List<int> _aad(Uint8List headerHash, int index) => [...headerHash, ..._u32(index)];

class BackupWriter {
  BackupWriter._(this._raf, this._key, this._headerHash);

  final RandomAccessFile _raf;
  final Uint8List _key;
  final Uint8List _headerHash;
  int _index = 0;

  static Future<BackupWriter> create(File file, String password, {KdfParams params = KdfParams.standard}) async {
    final salt = Bytes.random(16);
    final key = await deriveKey(secret: password, salt: salt, params: params);
    final header = Bytes.utf8Bytes(jsonEncode({
      'format': BackupFormat.version,
      'kdf': params.toJson(),
      'salt': Bytes.toB64(salt),
    }));
    final prefix = Bytes.concat([BackupFormat.magic, _u32(header.length), header]);
    final raf = await file.open(mode: FileMode.write);
    await raf.writeFrom(prefix);
    final hash = Uint8List.fromList(hl.sha256.convert(prefix).bytes);
    return BackupWriter._(raf, key, hash);
  }

  Future<void> _chunk(int type, List<int> payload) async {
    final plain = Uint8List(payload.length + 1)
      ..[0] = type
      ..setRange(1, payload.length + 1, payload);
    final sealed = await Aead.sealInBackground(_key, plain, aad: _aad(_headerHash, _index));
    await _raf.writeFrom(_u32(sealed.length));
    await _raf.writeFrom(sealed);
    _index++;
  }

  Future<void> addJson(Map<String, Object?> json) => _chunk(BackupFormat.typeJson, utf8.encode(jsonEncode(json)));

  Future<void> addAttachment(String uid, Uint8List bytes) {
    final uidBytes = Bytes.utf8Bytes(uid);
    return _chunk(BackupFormat.typeAttachment, [..._u32(uidBytes.length), ...uidBytes, ...bytes]);
  }

  Future<void> finish() async {
    await _chunk(BackupFormat.typeEnd, utf8.encode(jsonEncode({'chunks': _index})));
    await _raf.flush();
    await _raf.close();
    Bytes.wipe(_key);
  }

  Future<void> abort() async {
    try {
      await _raf.close();
    } catch (_) {}
    Bytes.wipe(_key);
  }
}

sealed class BackupChunk {}

class JsonChunk extends BackupChunk {
  JsonChunk(this.json);
  final Map<String, dynamic> json;
}

class AttachmentChunk extends BackupChunk {
  AttachmentChunk(this.uid, this.bytes);
  final String uid;
  final Uint8List bytes;
}

class BackupReader {
  BackupReader._(this._raf, this._key, this._headerHash, this.manifest);

  final RandomAccessFile _raf;
  final Uint8List _key;
  final Uint8List _headerHash;
  int _index = 1; // 第 0 块（清单）已在 open 时读取

  /// 第一块：备份清单（创建时间、数量等）。
  final Map<String, dynamic> manifest;

  /// 打开并用密码验证备份；密码错误抛出 [WrongSecret]。
  static Future<BackupReader> open(File file, String password) async {
    final raf = await file.open();
    try {
      final magic = await raf.read(BackupFormat.magic.length);
      if (!Bytes.constantTimeEquals(magic, BackupFormat.magic)) {
        throw const BackupFormatException('这不是 MemoIsle 备份文件');
      }
      final lenBytes = await raf.read(4);
      if (lenBytes.length != 4) throw const BackupFormatException('备份文件已损坏');
      final headerLen = ByteData.sublistView(lenBytes).getUint32(0);
      if (headerLen > 64 * 1024) throw const BackupFormatException('备份文件头异常');
      final header = await raf.read(headerLen);
      final json = jsonDecode(utf8.decode(header)) as Map<String, dynamic>;
      if ((json['format'] as int) > BackupFormat.version) {
        throw const BackupFormatException('备份来自更新版本的 MemoIsle，请先升级应用');
      }
      final params = KdfParams.fromJson(json['kdf'] as Map<String, dynamic>);
      final salt = Bytes.fromB64(json['salt'] as String);
      final key = await deriveKey(secret: password, salt: salt, params: params);
      final hash = Uint8List.fromList(
          hl.sha256.convert(Bytes.concat([magic, lenBytes, header])).bytes);

      final first = await _readSealed(raf);
      if (first == null) throw const BackupFormatException('备份文件为空');
      final Uint8List plain;
      try {
        plain = await Aead.openInBackground(key, first, aad: _aad(hash, 0));
      } on Object {
        Bytes.wipe(key);
        throw const WrongSecret();
      }
      if (plain.isEmpty || plain[0] != BackupFormat.typeJson) {
        throw const BackupFormatException('备份清单缺失');
      }
      final manifest = jsonDecode(utf8.decode(plain.sublist(1))) as Map<String, dynamic>;
      return BackupReader._(raf, key, hash, manifest);
    } catch (_) {
      await raf.close();
      rethrow;
    }
  }

  static Future<Uint8List?> _readSealed(RandomAccessFile raf) async {
    final lenBytes = await raf.read(4);
    if (lenBytes.isEmpty) return null;
    if (lenBytes.length != 4) throw const BackupFormatException('备份文件被截断');
    final len = ByteData.sublistView(lenBytes).getUint32(0);
    if (len < Aead.overhead || len > BackupFormat.maxChunk) {
      throw const BackupFormatException('备份分块长度异常');
    }
    final data = await raf.read(len);
    if (data.length != len) throw const BackupFormatException('备份文件被截断');
    return data;
  }

  /// 依次读取剩余分块；遇到结束标记时校验总数。
  Stream<BackupChunk> chunks() async* {
    try {
      while (true) {
        final sealed = await _readSealed(_raf);
        if (sealed == null) throw const BackupFormatException('备份文件不完整（缺少结束标记）');
        final Uint8List plain;
        try {
          plain = await Aead.openInBackground(_key, sealed, aad: _aad(_headerHash, _index));
        } on Object {
          throw const BackupFormatException('备份数据校验失败，文件可能已损坏或被篡改');
        }
        _index++;
        final type = plain[0];
        final body = Uint8List.sublistView(plain, 1);
        switch (type) {
          case BackupFormat.typeJson:
            yield JsonChunk(jsonDecode(utf8.decode(body)) as Map<String, dynamic>);
          case BackupFormat.typeAttachment:
            final uidLen = ByteData.sublistView(body, 0, 4).getUint32(0);
            final uid = utf8.decode(body.sublist(4, 4 + uidLen));
            yield AttachmentChunk(uid, Uint8List.fromList(body.sublist(4 + uidLen)));
          case BackupFormat.typeEnd:
            final end = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
            if (end['chunks'] != _index - 1) {
              throw const BackupFormatException('备份分块数量不一致');
            }
            return;
          default:
            throw BackupFormatException('未知的分块类型 $type');
        }
      }
    } finally {
      await close();
    }
  }

  bool _closed = false;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    Bytes.wipe(_key);
    await _raf.close();
  }
}
