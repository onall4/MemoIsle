import 'dart:io';
import 'package:biometric_storage/biometric_storage.dart';
import 'package:flutter/foundation.dart';

import '../crypto/bytes.dart';

enum BiometricAvailability { available, notEnrolled, unsupported }

/// 生物识别取回密钥失败的原因。
enum BiometricFailure { canceled, lockedOut, invalidated, missing, other }

class BiometricException implements Exception {
  const BiometricException(this.reason, [this.detail]);
  final BiometricFailure reason;
  final String? detail;

  String get message => switch (reason) {
        BiometricFailure.canceled => '已取消',
        BiometricFailure.lockedOut => '尝试次数过多，请稍后再试或使用主密码',
        BiometricFailure.invalidated => '系统生物识别信息已变更，请用主密码解锁后重新开启',
        BiometricFailure.missing => '未找到生物识别密钥，请用主密码解锁后重新开启',
        BiometricFailure.other => '生物识别失败${detail == null ? '' : '：$detail'}',
      };

  @override
  String toString() => message;
}

/// 把 DEK 存进系统安全硬件（iOS 钥匙串 / Android Keystore），
/// 读取时必须通过系统生物识别——密钥受硬件保护，不只是"界面上的一道锁"。
class BiometricService {
  static const _storageName = 'memoisle_dek_v1';

  static const _prompt = PromptInfo(
    androidPromptInfo: AndroidPromptInfo(
      title: '解锁 MemoIsle',
      subtitle: '验证身份以打开你的记录',
      negativeButton: '使用主密码',
      confirmationRequired: false,
    ),
    iosPromptInfo: IosPromptInfo(
      saveTitle: '开启生物识别解锁',
      accessTitle: '解锁 MemoIsle',
    ),
  );

  bool get _platformSupported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<BiometricAvailability> availability() async {
    if (!_platformSupported) return BiometricAvailability.unsupported;
    try {
      final r = await BiometricStorage().canAuthenticate();
      return switch (r) {
        CanAuthenticateResponse.success => BiometricAvailability.available,
        CanAuthenticateResponse.errorNoBiometricEnrolled ||
        CanAuthenticateResponse.errorPasscodeNotSet =>
          BiometricAvailability.notEnrolled,
        _ => BiometricAvailability.unsupported,
      };
    } catch (_) {
      return BiometricAvailability.unsupported;
    }
  }

  Future<BiometricStorageFile> _file() => BiometricStorage().getStorage(
        _storageName,
        options: StorageFileInitOptions(
          authenticationRequired: true,
          androidBiometricOnly: true,
          darwinBiometricOnly: true,
        ),
        promptInfo: _prompt,
      );

  Future<void> storeKey(Uint8List dek) async {
    try {
      final f = await _file();
      await f.write(Bytes.toB64(dek), promptInfo: _prompt);
    } on AuthException catch (e) {
      throw _map(e);
    }
  }

  Future<Uint8List> readKey() async {
    try {
      final f = await _file();
      final v = await f.read(promptInfo: _prompt);
      if (v == null || v.isEmpty) throw const BiometricException(BiometricFailure.missing);
      return Bytes.fromB64(v);
    } on AuthException catch (e) {
      throw _map(e);
    } on BiometricStorageException catch (e) {
      throw BiometricException(BiometricFailure.other, e.message);
    }
  }

  Future<void> deleteKey() async {
    if (!_platformSupported) return;
    try {
      final f = await _file();
      await f.delete(promptInfo: _prompt);
    } catch (e) {
      debugPrint('删除生物识别密钥失败：$e');
    }
  }

  BiometricException _map(AuthException e) => switch (e.code) {
        AuthExceptionCode.userCanceled || AuthExceptionCode.canceled =>
          const BiometricException(BiometricFailure.canceled),
        AuthExceptionCode.lockout || AuthExceptionCode.lockoutPermanent =>
          const BiometricException(BiometricFailure.lockedOut),
        AuthExceptionCode.keyInvalidated => const BiometricException(BiometricFailure.invalidated),
        _ => BiometricException(BiometricFailure.other, e.message),
      };
}
