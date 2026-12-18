import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/core/security/password_generator.dart';
import 'package:memoisle/core/security/password_strength.dart';
import 'package:memoisle/core/security/totp.dart';

void main() {
  group('TOTP（RFC 6238 附录 B 测试向量）', () {
    final t59 = DateTime.fromMillisecondsSinceEpoch(59 * 1000, isUtc: true);
    final t1111111109 = DateTime.fromMillisecondsSinceEpoch(1111111109 * 1000, isUtc: true);
    final t20000000000 = DateTime.fromMillisecondsSinceEpoch(20000000000 * 1000, isUtc: true);

    String b32(String ascii) => Base32.encode(utf8.encode(ascii));

    test('SHA1', () {
      final c = TotpConfig(secret: b32('12345678901234567890'), digits: 8);
      expect(c.generate(t59), '94287082');
      expect(c.generate(t1111111109), '07081804');
      expect(c.generate(t20000000000), '65353130');
    });

    test('SHA256', () {
      final c = TotpConfig(
          secret: b32('12345678901234567890123456789012'), digits: 8, algorithm: TotpAlgorithm.sha256);
      expect(c.generate(t59), '46119246');
      expect(c.generate(t1111111109), '68084774');
    });

    test('SHA512', () {
      final c = TotpConfig(
        secret: b32('1234567890123456789012345678901234567890123456789012345678901234'),
        digits: 8,
        algorithm: TotpAlgorithm.sha512,
      );
      expect(c.generate(t59), '90693936');
      expect(c.generate(t1111111109), '25091201');
    });

    test('解析 otpauth 链接并可往返', () {
      final c = TotpConfig.parse(
          'otpauth://totp/GitHub:alice%40example.com?secret=JBSWY3DPEHPK3PXP&issuer=GitHub&digits=6&period=30');
      expect(c.issuer, 'GitHub');
      expect(c.account, 'alice@example.com');
      expect(c.secret, 'JBSWY3DPEHPK3PXP');
      final again = TotpConfig.parse(c.toUri());
      expect(again.secret, c.secret);
      expect(again.issuer, c.issuer);
      expect(again.account, c.account);
    });

    test('裸密钥（带空格、小写）', () {
      final c = TotpConfig.parse('jbsw y3dp ehpk 3pxp');
      expect(c.secret, 'JBSWY3DPEHPK3PXP');
      expect(c.generate(DateTime.now()).length, 6);
    });

    test('无效密钥', () {
      expect(() => TotpConfig.parse('not a secret!'), throwsFormatException);
      expect(() => TotpConfig.parse('otpauth://hotp/x?secret=JBSWY3DPEHPK3PXP'), throwsFormatException);
    });

    test('Base32 往返', () {
      final data = utf8.encode('MemoIsle 海岛');
      expect(Base32.decode(Base32.encode(data)), data);
    });
  });

  group('密码强度', () {
    test('常见密码为很弱', () {
      expect(PasswordStrength.evaluate('123456').score, 0);
      expect(PasswordStrength.evaluate('woaini1314').score, 0);
      expect(PasswordStrength.evaluate('Password2024!').score, 0);
    });

    test('键盘序列与重复被降权', () {
      expect(PasswordStrength.evaluate('qwertyuiop').score, lessThanOrEqualTo(1));
      expect(PasswordStrength.evaluate('aaaaaaaaaaaa').score, 0);
    });

    test('随机长密码为很强', () {
      final p = PasswordGenerator.generate(const GeneratorOptions(length: 20));
      expect(PasswordStrength.evaluate(p).score, 4);
    });

    test('中文口令有较高熵', () {
      expect(PasswordStrength.evaluate('海上生明月天涯共此时').score, greaterThanOrEqualTo(3));
    });
  });

  group('密码生成器', () {
    test('长度与字符类别', () {
      for (var i = 0; i < 50; i++) {
        final p = PasswordGenerator.generate(const GeneratorOptions(length: 16));
        expect(p.length, 16);
        expect(RegExp(r'[a-z]').hasMatch(p), isTrue);
        expect(RegExp(r'[A-Z]').hasMatch(p), isTrue);
        expect(RegExp(r'\d').hasMatch(p), isTrue);
        expect(RegExp(r'[^A-Za-z0-9]').hasMatch(p), isTrue);
        expect(RegExp(r'[O0oIl1]').hasMatch(p), isFalse);
      }
    });

    test('只选数字', () {
      final p = PasswordGenerator.generate(const GeneratorOptions(
          length: 8, lowercase: false, uppercase: false, symbols: false, excludeAmbiguous: false));
      expect(RegExp(r'^\d{8}$').hasMatch(p), isTrue);
    });

    test('口令短语', () {
      final p = PasswordGenerator.passphrase(words: 4);
      expect(p.split('-').length, 5);
    });
  });
}
