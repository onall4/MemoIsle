import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// 字节工具：编码、比较、擦除。所有涉及密钥的代码都经过这里。
abstract final class Bytes {
  static final Random _rng = Random.secure();

  /// 密码学安全随机字节。
  static Uint8List random(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _rng.nextInt(256);
    }
    return out;
  }

  static String toHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static Uint8List fromHex(String hex) {
    if (hex.length.isOdd) throw const FormatException('hex 长度必须为偶数');
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static String toB64(List<int> bytes) => base64Encode(bytes);

  static Uint8List fromB64(String s) => base64Decode(s);

  static Uint8List utf8Bytes(String s) => Uint8List.fromList(utf8.encode(s));

  /// 常量时间比较，避免时序侧信道。
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// 尽力擦除内存中的敏感字节（Dart 无法保证没有副本，但能缩短暴露窗口）。
  static void wipe(Uint8List? bytes) {
    if (bytes == null) return;
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = 0;
    }
  }

  static Uint8List concat(List<List<int>> parts) {
    final total = parts.fold<int>(0, (n, p) => n + p.length);
    final out = Uint8List(total);
    var offset = 0;
    for (final p in parts) {
      out.setRange(offset, offset + p.length, p);
      offset += p.length;
    }
    return out;
  }
}
