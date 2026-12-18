import 'bytes.dart';

/// 紧急恢复码：25 位 Crockford Base32（约 125 bit 熵），分 5 组显示。
///
/// Crockford 字母表去掉了易混淆的 I、L、O、U，手抄和输入时不容易出错；
/// 输入时还会把 O→0、I/L→1 自动纠正。
abstract final class RecoveryCode {
  static const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const length = 25;
  static const groupSize = 5;

  static String generate() {
    final sb = StringBuffer();
    // 拒绝采样不需要：256 = 8 × 32，取模无偏差。
    final raw = Bytes.random(length);
    for (final b in raw) {
      sb.write(alphabet[b % 32]);
    }
    return sb.toString();
  }

  /// `ABCDE-FGHJK-...` 形式。
  static String format(String code) {
    final n = normalize(code);
    final groups = <String>[];
    for (var i = 0; i < n.length; i += groupSize) {
      groups.add(n.substring(i, i + groupSize > n.length ? n.length : i + groupSize));
    }
    return groups.join('-');
  }

  /// 统一大小写、去掉分隔符并纠正易混字符。
  static String normalize(String input) {
    final sb = StringBuffer();
    for (final ch in input.toUpperCase().split('')) {
      switch (ch) {
        case ' ' || '-' || '\t' || '\n':
          continue;
        case 'O':
          sb.write('0');
        case 'I' || 'L':
          sb.write('1');
        default:
          sb.write(ch);
      }
    }
    return sb.toString();
  }

  static bool isValid(String input) {
    final n = normalize(input);
    return n.length == length && n.split('').every(alphabet.contains);
  }
}
