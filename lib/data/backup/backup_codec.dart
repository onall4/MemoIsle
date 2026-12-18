import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;

/// `.memoisle` 备份文件格式（v2）：
///
/// ```
/// "MEMOISLE-BACKUP\0"   16 字节魔数
/// u32 header 长度 + header JSON（格式版本）
/// 若干分块：u32 长度 + u8 类型 + 内容
///   最后一块是带总数的结束标记，文件不完整可被发现。
/// ```
///
/// 分块写入让几百 MB 的照片备份也不必一次性载入内存。
abstract final class BackupFormat {
  static final magic = Uint8List.fromList([...'MEMOISLE-BACKUP'.codeUnits, 0]);
  static const version = 2;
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

class BackupWriter {
  BackupWriter._(this._raf);

  final RandomAccessFile _raf;
  int _index = 0;

  static Future<BackupWriter> create(File file) async {
    final header = utf8.encode(jsonEncode({'format': BackupFormat.version}));
    final raf = await file.open(mode: FileMode.write);
    await raf.writeFrom([...BackupFormat.magic, ..._u32(header.length), ...header]);
    return BackupWriter._(raf);
  }

  Future<void> _chunk(int type, List<int> payload) async {
    await _raf.writeFrom([..._u32(payload.length + 1), type]);
    await _raf.writeFrom(payload);
    _index++;
  }

  Future<void> addJson(Map<String, Object?> json) => _chunk(BackupFormat.typeJson, utf8.encode(jsonEncode(json)));

  Future<void> addAttachment(String uid, Uint8List bytes) {
    final uidBytes = utf8.encode(uid);
    return _chunk(BackupFormat.typeAttachment, [..._u32(uidBytes.length), ...uidBytes, ...bytes]);
  }

  Future<void> finish() async {
    await _chunk(BackupFormat.typeEnd, utf8.encode(jsonEncode({'chunks': _index})));
    await _raf.flush();
    await _raf.close();
  }

  Future<void> abort() async {
    try {
      await _raf.close();
    } catch (_) {}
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
  BackupReader._(this._raf, this.manifest);

  final RandomAccessFile _raf;
  int _index = 1; // 第 0 块（清单）已在 open 时读取

  /// 第一块：备份清单（创建时间、数量等）。
  final Map<String, dynamic> manifest;

  static Future<BackupReader> open(File file) async {
    final raf = await file.open();
    try {
      final magic = await raf.read(BackupFormat.magic.length);
      if (!listEquals(magic, BackupFormat.magic)) {
        throw const BackupFormatException('这不是 MemoIsle 备份文件');
      }
      final lenBytes = await raf.read(4);
      if (lenBytes.length != 4) throw const BackupFormatException('备份文件已损坏');
      final headerLen = ByteData.sublistView(lenBytes).getUint32(0);
      if (headerLen > 64 * 1024) throw const BackupFormatException('备份文件头异常');
      final format = _json(await raf.read(headerLen))['format'];
      if (format is! int) throw const BackupFormatException('备份文件已损坏');
      if (format < BackupFormat.version) {
        throw const BackupFormatException('这是旧版本导出的加密备份，当前版本无法读取');
      }
      if (format > BackupFormat.version) {
        throw const BackupFormatException('备份来自更新版本的 MemoIsle，请先升级应用');
      }

      final first = await _readChunk(raf);
      if (first == null) throw const BackupFormatException('备份文件为空');
      if (first[0] != BackupFormat.typeJson) throw const BackupFormatException('备份清单缺失');
      return BackupReader._(raf, _json(Uint8List.sublistView(first, 1)));
    } catch (_) {
      await raf.close();
      rethrow;
    }
  }

  static Map<String, dynamic> _json(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      throw const BackupFormatException('备份文件已损坏');
    }
  }

  static Future<Uint8List?> _readChunk(RandomAccessFile raf) async {
    final lenBytes = await raf.read(4);
    if (lenBytes.isEmpty) return null;
    if (lenBytes.length != 4) throw const BackupFormatException('备份文件不完整');
    final len = ByteData.sublistView(lenBytes).getUint32(0);
    if (len < 1 || len > BackupFormat.maxChunk) {
      throw const BackupFormatException('备份分块长度异常');
    }
    final data = await raf.read(len);
    if (data.length != len) throw const BackupFormatException('备份文件不完整');
    return data;
  }

  /// 依次读取剩余分块；遇到结束标记时校验总数。
  Stream<BackupChunk> chunks() async* {
    try {
      while (true) {
        final chunk = await _readChunk(_raf);
        if (chunk == null) throw const BackupFormatException('备份文件不完整（缺少结束标记）');
        _index++;
        final body = Uint8List.sublistView(chunk, 1);
        switch (chunk[0]) {
          case BackupFormat.typeJson:
            yield JsonChunk(_json(body));
          case BackupFormat.typeAttachment:
            final uidLen = ByteData.sublistView(body, 0, 4).getUint32(0);
            final uid = utf8.decode(body.sublist(4, 4 + uidLen));
            yield AttachmentChunk(uid, body.sublist(4 + uidLen));
          case BackupFormat.typeEnd:
            if (_json(body)['chunks'] != _index - 1) {
              throw const BackupFormatException('备份分块数量不一致');
            }
            return;
          default:
            throw BackupFormatException('未知的分块类型 ${chunk[0]}');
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
    await _raf.close();
  }
}
