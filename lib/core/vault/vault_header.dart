import 'dart:convert';
import 'dart:typed_data';

import '../crypto/bytes.dart';
import '../crypto/kdf.dart';

enum SlotType { password, recovery }

/// 一个"钥匙槽"：用某个秘密（主密码或恢复码）经 Argon2id 派生出的密钥，
/// 包裹（加密）同一把随机数据密钥 DEK。
///
/// 这样修改主密码只需重新包裹 DEK，不必重新加密整个数据库；
/// 恢复码是另一把能打开同一个 DEK 的独立钥匙。
class KeySlot {
  const KeySlot({
    required this.type,
    required this.kdf,
    required this.salt,
    required this.wrappedKey,
  });

  final SlotType type;
  final KdfParams kdf;
  final Uint8List salt;
  final Uint8List wrappedKey;

  /// 作为 AEAD 附加数据，防止把一个槽的密文挪到另一个槽里使用。
  List<int> get aad => Bytes.utf8Bytes('MemoIsle/slot/${type.name}/v1');

  Map<String, Object> toJson() => {
        'type': type.name,
        'kdf': kdf.toJson(),
        'salt': Bytes.toB64(salt),
        'wrapped': Bytes.toB64(wrappedKey),
      };

  factory KeySlot.fromJson(Map<String, dynamic> json) => KeySlot(
        type: SlotType.values.byName(json['type'] as String),
        kdf: KdfParams.fromJson(json['kdf'] as Map<String, dynamic>),
        salt: Bytes.fromB64(json['salt'] as String),
        wrappedKey: Bytes.fromB64(json['wrapped'] as String),
      );
}

/// vault.json：保险库的元数据，本身不含任何明文内容。
class VaultHeader {
  const VaultHeader({
    required this.format,
    required this.createdAt,
    required this.slots,
    required this.keyCheck,
    this.hint,
  });

  static const currentFormat = 1;

  final int format;
  final DateTime createdAt;
  final List<KeySlot> slots;

  /// DEK 的校验值（HKDF 派生的 16 字节），用于确认生物识别取回的密钥属于本保险库。
  final Uint8List keyCheck;

  /// 可选的密码提示，以明文存储——界面上会提醒用户不要写密码本身。
  final String? hint;

  KeySlot? slot(SlotType type) {
    for (final s in slots) {
      if (s.type == type) return s;
    }
    return null;
  }

  VaultHeader withSlot(KeySlot slot) => VaultHeader(
        format: format,
        createdAt: createdAt,
        slots: [...slots.where((s) => s.type != slot.type), slot],
        keyCheck: keyCheck,
        hint: hint,
      );

  VaultHeader withHint(String? hint) => VaultHeader(
        format: format,
        createdAt: createdAt,
        slots: slots,
        keyCheck: keyCheck,
        hint: (hint == null || hint.trim().isEmpty) ? null : hint.trim(),
      );

  String encode() => const JsonEncoder.withIndent('  ').convert({
        'format': format,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'slots': slots.map((s) => s.toJson()).toList(),
        'keyCheck': Bytes.toB64(keyCheck),
        if (hint != null) 'hint': hint,
      });

  factory VaultHeader.decode(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    final format = json['format'] as int;
    if (format > currentFormat) {
      throw const FormatException('保险库由更新版本的 MemoIsle 创建，请先升级应用');
    }
    return VaultHeader(
      format: format,
      createdAt: DateTime.parse(json['createdAt'] as String),
      slots: (json['slots'] as List)
          .map((e) => KeySlot.fromJson(e as Map<String, dynamic>))
          .toList(),
      keyCheck: Bytes.fromB64(json['keyCheck'] as String),
      hint: json['hint'] as String?,
    );
  }
}
