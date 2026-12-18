import 'dart:typed_data';

import 'package:hashlib/hashlib.dart' as hl;

/// RFC 4648 Base32（两步验证密钥的标准编码）。
abstract final class Base32 {
  static const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  static Uint8List decode(String input) {
    final clean = input.toUpperCase().replaceAll(RegExp(r'[\s\-=]'), '');
    if (clean.isEmpty) throw const FormatException('密钥为空');
    final out = <int>[];
    var buffer = 0;
    var bits = 0;
    for (final ch in clean.split('')) {
      final v = _alphabet.indexOf(ch);
      if (v < 0) throw FormatException('密钥包含无效字符：$ch');
      buffer = (buffer << 5) | v;
      bits += 5;
      if (bits >= 8) {
        bits -= 8;
        out.add((buffer >> bits) & 0xff);
      }
    }
    return Uint8List.fromList(out);
  }

  static String encode(List<int> bytes) {
    final sb = StringBuffer();
    var buffer = 0;
    var bits = 0;
    for (final b in bytes) {
      buffer = (buffer << 8) | b;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        sb.write(_alphabet[(buffer >> bits) & 31]);
      }
    }
    if (bits > 0) sb.write(_alphabet[(buffer << (5 - bits)) & 31]);
    return sb.toString();
  }

  static bool isValid(String input) {
    try {
      return decode(input).length >= 5;
    } on FormatException {
      return false;
    }
  }
}

enum TotpAlgorithm { sha1, sha256, sha512 }

/// 两步验证（TOTP，RFC 6238）配置，可从 `otpauth://` 链接解析。
class TotpConfig {
  const TotpConfig({
    required this.secret,
    this.algorithm = TotpAlgorithm.sha1,
    this.digits = 6,
    this.period = 30,
    this.issuer,
    this.account,
  });

  final String secret;
  final TotpAlgorithm algorithm;
  final int digits;
  final int period;
  final String? issuer;
  final String? account;

  /// 接受裸密钥或 `otpauth://totp/...` 链接。
  static TotpConfig parse(String input) {
    final text = input.trim();
    if (text.toLowerCase().startsWith('otpauth://')) return _parseUri(text);
    final secret = text.replaceAll(RegExp(r'\s'), '').toUpperCase();
    if (!Base32.isValid(secret)) throw const FormatException('不是有效的两步验证密钥');
    return TotpConfig(secret: secret);
  }

  static TotpConfig _parseUri(String text) {
    final uri = Uri.parse(text);
    if (uri.host.toLowerCase() != 'totp') {
      throw const FormatException('只支持基于时间的验证码（TOTP）');
    }
    final q = uri.queryParameters;
    final secret = (q['secret'] ?? '').replaceAll(RegExp(r'\s'), '').toUpperCase();
    if (!Base32.isValid(secret)) throw const FormatException('链接中的密钥无效');
    final label = Uri.decodeComponent(uri.path.replaceFirst('/', ''));
    String? issuer = q['issuer'];
    String? account = label;
    final colon = label.indexOf(':');
    if (colon >= 0) {
      issuer ??= label.substring(0, colon).trim();
      account = label.substring(colon + 1).trim();
    }
    final algorithm = switch ((q['algorithm'] ?? 'SHA1').toUpperCase()) {
      'SHA256' => TotpAlgorithm.sha256,
      'SHA512' => TotpAlgorithm.sha512,
      _ => TotpAlgorithm.sha1,
    };
    final digits = int.tryParse(q['digits'] ?? '') ?? 6;
    final period = int.tryParse(q['period'] ?? '') ?? 30;
    return TotpConfig(
      secret: secret,
      algorithm: algorithm,
      digits: digits.clamp(6, 8),
      period: period.clamp(10, 120),
      issuer: (issuer == null || issuer.isEmpty) ? null : issuer,
      account: account.isEmpty ? null : account,
    );
  }

  /// 存储格式：始终序列化为标准 otpauth 链接，便于导出到其他验证器。
  String toUri() {
    final label = [?issuer, account ?? ''].join(':');
    return Uri(
      scheme: 'otpauth',
      host: 'totp',
      path: '/$label',
      queryParameters: {
        'secret': secret,
        'issuer': ?issuer,
        if (algorithm != TotpAlgorithm.sha1) 'algorithm': algorithm.name.toUpperCase(),
        if (digits != 6) 'digits': '$digits',
        if (period != 30) 'period': '$period',
      },
    ).toString();
  }

  String generate(DateTime now) {
    final counter = now.millisecondsSinceEpoch ~/ 1000 ~/ period;
    return hotp(counter);
  }

  /// 当前验证码还剩几秒有效。
  int secondsRemaining(DateTime now) {
    final s = now.millisecondsSinceEpoch ~/ 1000;
    return period - (s % period);
  }

  /// RFC 4226 HOTP。
  String hotp(int counter) {
    final key = Base32.decode(secret);
    final msg = ByteData(8)..setUint64(0, counter);
    final mac = switch (algorithm) {
      TotpAlgorithm.sha1 => hl.sha1.hmac.by(key).convert(msg.buffer.asUint8List()).bytes,
      TotpAlgorithm.sha256 => hl.sha256.hmac.by(key).convert(msg.buffer.asUint8List()).bytes,
      TotpAlgorithm.sha512 => hl.sha512.hmac.by(key).convert(msg.buffer.asUint8List()).bytes,
    };
    final offset = mac[mac.length - 1] & 0x0f;
    final binary = ((mac[offset] & 0x7f) << 24) |
        ((mac[offset + 1] & 0xff) << 16) |
        ((mac[offset + 2] & 0xff) << 8) |
        (mac[offset + 3] & 0xff);
    var mod = 1;
    for (var i = 0; i < digits; i++) {
      mod *= 10;
    }
    return (binary % mod).toString().padLeft(digits, '0');
  }
}
