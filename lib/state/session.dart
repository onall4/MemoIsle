import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/crypto/bytes.dart';
import '../core/vault/biometric_service.dart';
import '../core/vault/vault_service.dart';
import '../data/db/connection.dart';
import '../data/db/database.dart';
import '../data/repositories/attachment_store.dart';
import '../data/repositories/record_repository.dart';
import 'settings.dart';

/// 在 main() 中注入（依赖应用私有目录）。
final vaultPathsProvider = Provider<VaultPaths>((ref) => throw UnimplementedError());
final vaultServiceProvider = Provider<VaultService>((ref) => VaultService(ref.watch(vaultPathsProvider)));
final biometricServiceProvider = Provider<BiometricService>((ref) => BiometricService());

enum VaultStatus { loading, uninitialized, locked, unlocked }

/// 解锁后的运行时资源。锁定时全部关闭并擦除密钥。
class UnlockedVault {
  UnlockedVault(this.session, this.db, this.repo);
  final VaultSession session;
  final AppDatabase db;
  final RecordRepository repo;

  Future<void> close() async {
    repo.attachments.dispose();
    await db.close();
    session.close();
  }
}

class SessionState {
  const SessionState(this.status, {this.vault, this.hint, this.error});
  final VaultStatus status;
  final UnlockedVault? vault;
  final String? hint;
  final String? error;
}

/// 保险库已被锁定期间仍在等待的失败（例如 UI 已离开）。
class LockedOut implements Exception {
  const LockedOut(this.until);
  final DateTime until;
}

class SessionNotifier extends Notifier<SessionState> {
  VaultService get _vault => ref.read(vaultServiceProvider);
  BiometricService get _bio => ref.read(biometricServiceProvider);
  SettingsNotifier get _settings => ref.read(settingsProvider.notifier);

  @override
  SessionState build() {
    Future.microtask(_init);
    return const SessionState(VaultStatus.loading);
  }

  Future<void> _init() async {
    try {
      if (await _vault.exists()) {
        final header = await _vault.readHeader();
        state = SessionState(VaultStatus.locked, hint: header.hint);
      } else {
        state = const SessionState(VaultStatus.uninitialized);
      }
    } catch (e) {
      state = SessionState(VaultStatus.locked, error: '读取保险库失败：$e');
    }
  }

  /// 创建保险库并直接进入解锁状态，返回只显示一次的恢复码。
  Future<String> create(String password, {String? hint}) async {
    final creation = await _vault.create(password, hint: hint);
    await _open(creation.session, hint: hint);
    return creation.recoveryCode;
  }

  void _checkLockout() {
    final until = ref.read(settingsProvider).lockoutUntil;
    if (until != null && until.isAfter(DateTime.now())) throw LockedOut(until);
  }

  Future<void> unlockWithPassword(String password) async {
    _checkLockout();
    try {
      final session = await _vault.unlockWithPassword(password);
      _settings.resetFailures();
      await _open(session, hint: state.hint);
    } on WrongSecret {
      _settings.recordFailure();
      rethrow;
    }
  }

  /// 用恢复码解锁，并立即设置新的主密码。
  Future<void> unlockWithRecovery(String code, String newPassword, {String? hint}) async {
    _checkLockout();
    final VaultSession session;
    try {
      session = await _vault.unlockWithRecoveryCode(code);
    } on WrongSecret {
      _settings.recordFailure();
      rethrow;
    }
    _settings.resetFailures();
    await _vault.changePassword(session, newPassword, hint: hint);
    await _open(session, hint: hint);
  }

  Future<void> unlockWithBiometric() async {
    final key = await _bio.readKey();
    try {
      final session = await _vault.unlockWithKey(key);
      _settings.resetFailures();
      await _open(session, hint: state.hint);
    } on WrongSecret {
      // 钥匙串里的密钥不属于当前保险库（例如重装后残留），作废它。
      await disableBiometric();
      throw const BiometricException(BiometricFailure.invalidated);
    } finally {
      Bytes.wipe(key);
    }
  }

  Future<void> _open(VaultSession session, {String? hint}) async {
    final paths = ref.read(vaultPathsProvider);
    final db = openEncryptedDatabase(paths.database, session.databaseKeyHex);
    try {
      // 立即触发一次查询，让密钥错误或加密库缺失在这里暴露。
      await db.customSelect('SELECT 1').get();
    } catch (e) {
      await db.close();
      session.close();
      rethrow;
    }
    final repo = RecordRepository(db, AttachmentStore(paths.attachments, session.fileKey));
    final old = state.vault;
    state = SessionState(VaultStatus.unlocked, vault: UnlockedVault(session, db, repo), hint: hint);
    await old?.close();
    unawaited(repo.maintenance().catchError((Object e) => debugPrint('maintenance: $e')));
  }

  Future<void> lock() async {
    final v = state.vault;
    if (v == null) return;
    String? hint;
    try {
      hint = (await _vault.readHeader()).hint;
    } catch (_) {}
    state = SessionState(VaultStatus.locked, hint: hint);
    // 等已解锁界面卸载、数据库流订阅取消后再关闭连接。
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await v.close();
  }

  Future<void> changePassword(String currentPassword, String newPassword, {String? hint}) async {
    // 先用旧密码验证，防止有人拿着已解锁的手机改密码。
    final check = await _vault.unlockWithPassword(currentPassword);
    check.close();
    final v = state.vault!;
    await _vault.changePassword(v.session, newPassword, hint: hint);
    state = SessionState(VaultStatus.unlocked, vault: v, hint: hint);
  }

  Future<bool> verifyPassword(String password) async {
    try {
      (await _vault.unlockWithPassword(password)).close();
      return true;
    } on WrongSecret {
      return false;
    }
  }

  Future<String> regenerateRecoveryCode() => _vault.regenerateRecoveryCode(state.vault!.session);

  Future<void> enableBiometric() async {
    await _bio.storeKey(state.vault!.session.dek);
    _settings.setBiometric(true);
  }

  Future<void> disableBiometric() async {
    await _bio.deleteKey();
    _settings.setBiometric(false);
  }

  /// 不可逆：删除全部数据。
  Future<void> destroyVault() async {
    final v = state.vault;
    state = const SessionState(VaultStatus.loading);
    await v?.close();
    await _bio.deleteKey();
    await _vault.destroy();
    await _settings.resetAll();
    state = const SessionState(VaultStatus.uninitialized);
  }
}

final sessionProvider = NotifierProvider<SessionNotifier, SessionState>(SessionNotifier.new);

/// 只在已解锁的界面中使用。
final repoProvider = Provider<RecordRepository>((ref) {
  final vault = ref.watch(sessionProvider.select((s) => s.vault));
  if (vault == null) throw StateError('保险库已锁定');
  return vault.repo;
});
