import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/core/crypto/aead.dart';
import 'package:memoisle/core/crypto/bytes.dart';
import 'package:memoisle/core/crypto/kdf.dart';
import 'package:memoisle/core/crypto/recovery_code.dart';
import 'package:memoisle/core/vault/vault_service.dart';

void main() {
  group('Aead', () {
    test('加解密往返', () async {
      final key = Bytes.random(32);
      final msg = Bytes.utf8Bytes('今天的海很蓝 🌊');
      final sealed = await Aead.seal(key, msg, aad: [1, 2, 3]);
      expect(sealed.length, msg.length + Aead.overhead);
      expect(await Aead.open(key, sealed, aad: [1, 2, 3]), msg);
    });

    test('密文被篡改时拒绝解密', () async {
      final key = Bytes.random(32);
      final sealed = await Aead.seal(key, Bytes.utf8Bytes('secret'));
      sealed[30] ^= 0x01;
      expect(() => Aead.open(key, sealed), throwsA(isA<DecryptionFailed>()));
    });

    test('附加数据不匹配时拒绝解密', () async {
      final key = Bytes.random(32);
      final sealed = await Aead.seal(key, [1, 2, 3], aad: [1]);
      expect(() => Aead.open(key, sealed, aad: [2]), throwsA(isA<DecryptionFailed>()));
    });

    test('错误密钥无法解密', () async {
      final sealed = await Aead.seal(Bytes.random(32), [9, 9, 9]);
      expect(() => Aead.open(Bytes.random(32), sealed), throwsA(isA<DecryptionFailed>()));
    });

    test('后台 isolate 处理大数据', () async {
      final key = Bytes.random(32);
      final big = Uint8List(300 * 1024)..fillRange(0, 1000, 7);
      final sealed = await Aead.sealInBackground(key, big);
      expect(await Aead.openInBackground(key, sealed), big);
    });
  });

  group('KDF', () {
    test('Argon2id 对相同输入结果确定、盐不同结果不同', () async {
      final salt = Uint8List.fromList(List.generate(16, (i) => i));
      final a = await deriveKey(secret: 'pw', salt: salt, params: KdfParams.fastForTests);
      final b = await deriveKey(secret: 'pw', salt: salt, params: KdfParams.fastForTests);
      final c = await deriveKey(secret: 'pw', salt: Bytes.random(16), params: KdfParams.fastForTests);
      expect(a, b);
      expect(a, isNot(c));
      expect(a.length, 32);
    });

    test('拒绝被篡改的极端参数', () {
      expect(() => KdfParams.fromJson({'alg': 'argon2id', 'm': 1 << 30, 't': 3, 'p': 1}),
          throwsFormatException);
      expect(() => KdfParams.fromJson({'alg': 'scrypt', 'm': 1024, 't': 3, 'p': 1}),
          throwsFormatException);
    });

    test('HKDF 用途分离', () {
      final k = Bytes.random(32);
      expect(hkdfSha256(k, 'db'), isNot(hkdfSha256(k, 'files')));
      expect(hkdfSha256(k, 'db'), hkdfSha256(k, 'db'));
    });
  });

  group('RecoveryCode', () {
    test('生成、格式化与纠错', () {
      final code = RecoveryCode.generate();
      expect(code.length, 25);
      expect(RecoveryCode.isValid(code), isTrue);
      final formatted = RecoveryCode.format(code);
      expect(formatted.split('-').length, 5);
      expect(RecoveryCode.normalize(formatted.toLowerCase()), code);
      expect(RecoveryCode.normalize('o1-IL'), '0111');
    });
  });

  group('VaultService', () {
    late Directory dir;
    late VaultService vault;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('memoisle_test');
      vault = VaultService(VaultPaths(Directory('${dir.path}/vault')), kdfParams: KdfParams.fastForTests);
    });

    tearDown(() => dir.delete(recursive: true));

    test('创建后可用主密码和恢复码解锁，得到同一把 DEK', () async {
      final created = await vault.create('海岛 correct horse', hint: '  一句诗  ');
      final dek = Uint8List.fromList(created.session.dek);
      expect(await vault.exists(), isTrue);
      expect((await vault.readHeader()).hint, '一句诗');

      final s1 = await vault.unlockWithPassword('海岛 correct horse');
      expect(s1.dek, dek);
      final s2 = await vault.unlockWithRecoveryCode(RecoveryCode.format(created.recoveryCode).toLowerCase());
      expect(s2.dek, dek);
      expect(s1.databaseKeyHex, s2.databaseKeyHex);
      expect(s1.databaseKeyHex.length, 64);
    });

    test('错误密码被拒绝', () async {
      await vault.create('right');
      expect(() => vault.unlockWithPassword('wrong'), throwsA(isA<WrongSecret>()));
      expect(() => vault.unlockWithRecoveryCode('AAAAA-AAAAA-AAAAA-AAAAA-AAAAA'),
          throwsA(isA<WrongSecret>()));
    });

    test('修改主密码后旧密码失效，数据密钥不变', () async {
      final created = await vault.create('old-pass');
      final dek = Uint8List.fromList(created.session.dek);
      await vault.changePassword(created.session, 'new-pass', hint: 'h');
      expect(() => vault.unlockWithPassword('old-pass'), throwsA(isA<WrongSecret>()));
      expect((await vault.unlockWithPassword('new-pass')).dek, dek);
      // 恢复码不受影响
      expect((await vault.unlockWithRecoveryCode(created.recoveryCode)).dek, dek);
    });

    test('重新生成恢复码后旧码失效', () async {
      final created = await vault.create('pw');
      final fresh = await vault.regenerateRecoveryCode(created.session);
      expect(() => vault.unlockWithRecoveryCode(created.recoveryCode), throwsA(isA<WrongSecret>()));
      expect((await vault.unlockWithRecoveryCode(fresh)).dek, created.session.dek);
    });

    test('生物识别路径校验密钥归属', () async {
      final created = await vault.create('pw');
      final ok = await vault.unlockWithKey(Uint8List.fromList(created.session.dek));
      expect(ok.dek, created.session.dek);
      expect(() => vault.unlockWithKey(Bytes.random(32)), throwsA(isA<WrongSecret>()));
    });

    test('锁定后会话密钥被擦除', () async {
      final created = await vault.create('pw');
      final s = created.session;
      s.close();
      expect(() => s.dek, throwsStateError);
    });

    test('头文件不含明文密码', () async {
      await vault.create('super-secret-password', hint: 'hint');
      final raw = await vault.paths.header.readAsString();
      expect(raw.contains('super-secret-password'), isFalse);
    });
  });
}
