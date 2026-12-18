import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/core/util/totp.dart';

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
}
