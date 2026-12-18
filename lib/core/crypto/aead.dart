import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

import 'bytes.dart';

/// 解密失败（密钥错误或数据被篡改）。
class DecryptionFailed implements Exception {
  const DecryptionFailed([this.message = '解密失败：密钥错误或数据已损坏']);
  final String message;
  @override
  String toString() => message;
}

/// XChaCha20-Poly1305 认证加密。
///
/// 选择它而非 AES-GCM 的原因：
/// * 24 字节随机 nonce，随机生成也不必担心碰撞；
/// * 纯 Dart 实现比 AES-GCM 快约 2 倍，且没有查表带来的时序侧信道。
///
/// 封装格式：`nonce(24) || ciphertext || mac(16)`。
abstract final class Aead {
  static const nonceLength = 24;
  static const macLength = 16;
  static const keyLength = 32;
  static const overhead = nonceLength + macLength;

  static final DartXchacha20 _alg = DartXchacha20.poly1305Aead();

  static Future<Uint8List> seal(
    Uint8List key,
    List<int> plaintext, {
    List<int> aad = const <int>[],
  }) async {
    _checkKey(key);
    final nonce = Bytes.random(nonceLength);
    final box = await _alg.encrypt(
      plaintext,
      secretKey: SecretKeyData(key),
      nonce: nonce,
      aad: aad,
    );
    return Bytes.concat([nonce, box.cipherText, box.mac.bytes]);
  }

  static Future<Uint8List> open(
    Uint8List key,
    Uint8List sealed, {
    List<int> aad = const <int>[],
  }) async {
    _checkKey(key);
    if (sealed.length < overhead) throw const DecryptionFailed('数据过短');
    final nonce = Uint8List.sublistView(sealed, 0, nonceLength);
    final cipherText = Uint8List.sublistView(sealed, nonceLength, sealed.length - macLength);
    final mac = Uint8List.sublistView(sealed, sealed.length - macLength);
    try {
      final clear = await _alg.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
        secretKey: SecretKeyData(key),
        aad: aad,
      );
      return clear is Uint8List ? clear : Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const DecryptionFailed();
    }
  }

  /// 大块数据（照片、备份分块）在后台 isolate 加解密，避免掉帧。
  static Future<Uint8List> sealInBackground(Uint8List key, Uint8List plaintext,
          {List<int> aad = const <int>[]}) =>
      plaintext.length < 64 * 1024
          ? seal(key, plaintext, aad: aad)
          : Isolate.run(() => seal(key, plaintext, aad: aad));

  static Future<Uint8List> openInBackground(Uint8List key, Uint8List sealed,
          {List<int> aad = const <int>[]}) =>
      sealed.length < 64 * 1024
          ? open(key, sealed, aad: aad)
          : Isolate.run(() => open(key, sealed, aad: aad));

  static void _checkKey(Uint8List key) {
    if (key.length != keyLength) {
      throw ArgumentError('密钥长度必须为 $keyLength 字节');
    }
  }
}
