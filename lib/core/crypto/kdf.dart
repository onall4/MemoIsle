import 'dart:isolate';
import 'dart:typed_data';

import 'package:hashlib/hashlib.dart' as hl;

import 'bytes.dart';

/// Argon2id 参数。保存在 vault.json 中，以便将来在不破坏旧数据的前提下升级强度。
class KdfParams {
  const KdfParams({
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
  });

  /// 默认参数：64 MiB / 3 轮 / 1 路，参考 RFC 9106 第二推荐档，
  /// 在主流手机上约 0.3–0.8 秒。
  static const standard = KdfParams(memoryKiB: 65536, iterations: 3, parallelism: 1);

  /// 仅用于测试，速度快。
  static const fastForTests = KdfParams(memoryKiB: 1024, iterations: 1, parallelism: 1);

  final int memoryKiB;
  final int iterations;
  final int parallelism;

  Map<String, Object> toJson() => {
        'alg': 'argon2id',
        'm': memoryKiB,
        't': iterations,
        'p': parallelism,
      };

  factory KdfParams.fromJson(Map<String, dynamic> json) {
    if (json['alg'] != 'argon2id') {
      throw FormatException('不支持的 KDF：${json['alg']}');
    }
    final p = KdfParams(
      memoryKiB: json['m'] as int,
      iterations: json['t'] as int,
      parallelism: json['p'] as int,
    );
    // 防御被篡改的头文件让设备耗尽内存或长时间卡死。
    if (p.memoryKiB < 8 || p.memoryKiB > 1024 * 1024 || p.iterations < 1 || p.iterations > 64 ||
        p.parallelism < 1 || p.parallelism > 16) {
      throw const FormatException('KDF 参数超出安全范围');
    }
    return p;
  }
}

/// Argon2id 派生 32 字节密钥。在后台 isolate 中运行，避免界面卡顿。
Future<Uint8List> deriveKey({
  required String secret,
  required Uint8List salt,
  required KdfParams params,
}) async {
  final secretBytes = Bytes.utf8Bytes(secret);
  try {
    return await Isolate.run(() => deriveKeySync(secretBytes, salt, params));
  } finally {
    Bytes.wipe(secretBytes);
  }
}

Uint8List deriveKeySync(Uint8List secretBytes, Uint8List salt, KdfParams params) {
  final argon = hl.Argon2(
    type: hl.Argon2Type.argon2id,
    hashLength: 32,
    iterations: params.iterations,
    parallelism: params.parallelism,
    memorySizeKB: params.memoryKiB,
    salt: salt,
  );
  return Uint8List.fromList(argon.convert(secretBytes).bytes);
}

/// HKDF-SHA256，从主数据密钥（DEK）派生用途分离的子密钥。
Uint8List hkdfSha256(Uint8List ikm, String info, {int length = 32}) {
  final hkdf = hl.HKDF(
    hl.sha256.hmac,
    salt: Bytes.utf8Bytes('MemoIsle/v1'),
    info: Bytes.utf8Bytes(info),
    keyLength: length,
  );
  return Uint8List.fromList(hkdf.convert(ikm).bytes);
}
