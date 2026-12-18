import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../crypto/aead.dart';
import '../crypto/bytes.dart';
import '../crypto/kdf.dart';
import '../crypto/recovery_code.dart';
import 'vault_header.dart';

/// 保险库在磁盘上的布局。
class VaultPaths {
  VaultPaths(this.root);

  final Directory root;

  File get header => File(p.join(root.path, 'vault.json'));
  File get database => File(p.join(root.path, 'memoisle.db'));
  Directory get attachments => Directory(p.join(root.path, 'attachments'));
}

/// 错误的主密码 / 恢复码。
class WrongSecret implements Exception {
  const WrongSecret();
  @override
  String toString() => '密码不正确';
}

/// 解锁后的会话：持有 DEK 及派生出的子密钥，锁定时擦除。
class VaultSession {
  VaultSession(Uint8List dek)
      : _dek = Uint8List.fromList(dek),
        _dbKey = hkdfSha256(dek, 'db'),
        _fileKey = hkdfSha256(dek, 'files');

  final Uint8List _dek;
  final Uint8List _dbKey;
  final Uint8List _fileKey;
  bool _closed = false;

  bool get isClosed => _closed;

  Uint8List get dek => _guard(_dek);

  /// 交给 SQLite3MultipleCiphers 的密钥（十六进制，作为口令再经其内部 KDF）。
  String get databaseKeyHex => Bytes.toHex(_guard(_dbKey));

  /// 加密附件文件用的密钥。
  Uint8List get fileKey => _guard(_fileKey);

  Uint8List _guard(Uint8List k) {
    if (_closed) throw StateError('保险库已锁定');
    return k;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    Bytes.wipe(_dek);
    Bytes.wipe(_dbKey);
    Bytes.wipe(_fileKey);
  }
}

/// 创建保险库的结果：恢复码只会在这里出现一次，之后无法再查看。
class VaultCreation {
  const VaultCreation(this.session, this.recoveryCode);
  final VaultSession session;
  final String recoveryCode;
}

/// 负责保险库的创建、解锁与钥匙槽管理。
///
/// 密钥层级：
/// ```
/// 主密码 ──Argon2id──▶ KEK₁ ─┐
///                            ├─ 解开 ─▶ DEK（随机 256 bit）─HKDF─▶ 数据库密钥 / 附件密钥
/// 恢复码 ──Argon2id──▶ KEK₂ ─┘
/// 生物识别 ──系统钥匙串/Keystore──▶ DEK
/// ```
class VaultService {
  VaultService(this.paths, {this.kdfParams = KdfParams.standard});

  final VaultPaths paths;
  final KdfParams kdfParams;

  Future<bool> exists() => paths.header.exists();

  Future<VaultHeader> readHeader() async =>
      VaultHeader.decode(await paths.header.readAsString());

  Future<VaultCreation> create(String password, {String? hint}) async {
    if (await exists()) {
      throw StateError('保险库已存在');
    }
    await paths.root.create(recursive: true);
    await paths.attachments.create(recursive: true);

    final dek = Bytes.random(32);
    try {
      final recovery = RecoveryCode.generate();
      final slots = await Future.wait([
        _makeSlot(SlotType.password, password, dek),
        _makeSlot(SlotType.recovery, recovery, dek),
      ]);
      final header = VaultHeader(
        format: VaultHeader.currentFormat,
        createdAt: DateTime.now(),
        slots: slots,
        keyCheck: keyCheckOf(dek),
      ).withHint(hint);
      await _writeHeader(header);
      return VaultCreation(VaultSession(dek), recovery);
    } finally {
      Bytes.wipe(dek);
    }
  }

  Future<VaultSession> unlockWithPassword(String password) =>
      _unlock(SlotType.password, password);

  Future<VaultSession> unlockWithRecoveryCode(String code) =>
      _unlock(SlotType.recovery, RecoveryCode.normalize(code));

  /// 生物识别路径：DEK 直接来自系统安全存储，仍需校验它确实能打开保险库。
  Future<VaultSession> unlockWithKey(Uint8List dek) async {
    final header = await readHeader();
    if (dek.length != 32 || !Bytes.constantTimeEquals(keyCheckOf(dek), header.keyCheck)) {
      throw const WrongSecret();
    }
    return VaultSession(dek);
  }

  static Uint8List keyCheckOf(Uint8List dek) => hkdfSha256(dek, 'check', length: 16);

  /// 修改主密码：只重新包裹 DEK，数据库与附件无需重新加密。
  Future<void> changePassword(VaultSession session, String newPassword, {String? hint}) async {
    final header = await readHeader();
    final slot = await _makeSlot(SlotType.password, newPassword, session.dek);
    await _writeHeader(header.withSlot(slot).withHint(hint));
  }

  /// 生成新的恢复码，旧恢复码立即失效。
  Future<String> regenerateRecoveryCode(VaultSession session) async {
    final header = await readHeader();
    final recovery = RecoveryCode.generate();
    final slot = await _makeSlot(SlotType.recovery, recovery, session.dek);
    await _writeHeader(header.withSlot(slot));
    return recovery;
  }

  /// 不可逆地删除整个保险库。
  Future<void> destroy() async {
    if (await paths.root.exists()) {
      await paths.root.delete(recursive: true);
    }
  }

  Future<VaultSession> _unlock(SlotType type, String secret) async {
    final header = await readHeader();
    final slot = header.slot(type);
    if (slot == null) throw StateError('缺少 ${type.name} 钥匙槽');
    final kek = await deriveKey(secret: secret, salt: slot.salt, params: slot.kdf);
    try {
      final dek = await Aead.open(kek, slot.wrappedKey, aad: slot.aad);
      try {
        if (!Bytes.constantTimeEquals(keyCheckOf(dek), header.keyCheck)) {
          throw const FormatException('保险库头文件已损坏：密钥校验值不匹配');
        }
        return VaultSession(dek);
      } finally {
        Bytes.wipe(dek);
      }
    } on DecryptionFailed {
      throw const WrongSecret();
    } finally {
      Bytes.wipe(kek);
    }
  }

  Future<KeySlot> _makeSlot(SlotType type, String secret, Uint8List dek) async {
    final salt = Bytes.random(16);
    final kek = await deriveKey(secret: secret, salt: salt, params: kdfParams);
    try {
      final placeholder = KeySlot(type: type, kdf: kdfParams, salt: salt, wrappedKey: Uint8List(0));
      final wrapped = await Aead.seal(kek, dek, aad: placeholder.aad);
      return KeySlot(type: type, kdf: kdfParams, salt: salt, wrappedKey: wrapped);
    } finally {
      Bytes.wipe(kek);
    }
  }

  /// 原子写入：先写临时文件再重命名，断电也不会留下半个头文件。
  Future<void> _writeHeader(VaultHeader header) async {
    final tmp = File('${paths.header.path}.tmp');
    await tmp.writeAsString(header.encode(), flush: true);
    await tmp.rename(paths.header.path);
  }
}
