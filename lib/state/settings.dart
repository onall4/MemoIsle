import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/repositories/record_repository.dart';

/// 在 main() 中注入。
final sharedPrefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError());

/// 应用偏好（非敏感，解锁前也需要读取，因此不放在加密库中）。
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.biometricEnabled = false,
    this.autoLockSeconds = 30,
    this.idleLockMinutes = 10,
    this.clipboardClearSeconds = 45,
    this.secureScreen = true,
    this.privacyCover = true,
    this.failedAttempts = 0,
    this.lockoutUntil,
    this.backupReminderDays = 14,
    this.sortMode = SortMode.updated,
  });

  final ThemeMode themeMode;
  final bool biometricEnabled;

  /// 切到后台多久后上锁；0 表示立即。
  final int autoLockSeconds;

  /// 前台无操作多久后上锁；0 表示关闭。
  final int idleLockMinutes;

  /// 复制密码后多久清空剪贴板；0 表示不清除。
  final int clipboardClearSeconds;

  /// Android：禁止截屏与录屏。
  final bool secureScreen;

  /// 多任务界面中遮挡内容。
  final bool privacyCover;

  final int failedAttempts;
  final DateTime? lockoutUntil;

  /// 多少天未备份时提醒；0 表示不提醒。
  final int backupReminderDays;

  /// 文件夹中记录的排序方式。
  final SortMode sortMode;

  static const autoLockOptions = <int, String>{0: '立即', 30: '30 秒', 60: '1 分钟', 300: '5 分钟', 900: '15 分钟'};
  static const idleLockOptions = <int, String>{0: '关闭', 5: '5 分钟', 10: '10 分钟', 30: '30 分钟'};
  static const clipboardOptions = <int, String>{0: '不清除', 30: '30 秒', 45: '45 秒', 90: '90 秒', 180: '3 分钟'};
  static const reminderOptions = <int, String>{0: '不提醒', 7: '每 7 天', 14: '每 14 天', 30: '每 30 天'};

  AppSettings copyWith({
    ThemeMode? themeMode,
    bool? biometricEnabled,
    int? autoLockSeconds,
    int? idleLockMinutes,
    int? clipboardClearSeconds,
    bool? secureScreen,
    bool? privacyCover,
    int? failedAttempts,
    DateTime? Function()? lockoutUntil,
    int? backupReminderDays,
    SortMode? sortMode,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        biometricEnabled: biometricEnabled ?? this.biometricEnabled,
        autoLockSeconds: autoLockSeconds ?? this.autoLockSeconds,
        idleLockMinutes: idleLockMinutes ?? this.idleLockMinutes,
        clipboardClearSeconds: clipboardClearSeconds ?? this.clipboardClearSeconds,
        secureScreen: secureScreen ?? this.secureScreen,
        privacyCover: privacyCover ?? this.privacyCover,
        failedAttempts: failedAttempts ?? this.failedAttempts,
        lockoutUntil: lockoutUntil != null ? lockoutUntil() : this.lockoutUntil,
        backupReminderDays: backupReminderDays ?? this.backupReminderDays,
        sortMode: sortMode ?? this.sortMode,
      );
}

class SettingsNotifier extends Notifier<AppSettings> {
  SharedPreferences get _p => ref.read(sharedPrefsProvider);

  @override
  AppSettings build() {
    final p = ref.watch(sharedPrefsProvider);
    final lockout = p.getInt('lockout_until');
    return AppSettings(
      themeMode: ThemeMode.values[(p.getInt('theme_mode') ?? 0).clamp(0, 2)],
      biometricEnabled: p.getBool('biometric') ?? false,
      autoLockSeconds: p.getInt('auto_lock') ?? 30,
      idleLockMinutes: p.getInt('idle_lock') ?? 10,
      clipboardClearSeconds: p.getInt('clipboard_clear') ?? 45,
      secureScreen: p.getBool('secure_screen') ?? true,
      privacyCover: p.getBool('privacy_cover') ?? true,
      failedAttempts: p.getInt('failed_attempts') ?? 0,
      lockoutUntil: lockout == null ? null : DateTime.fromMillisecondsSinceEpoch(lockout),
      backupReminderDays: p.getInt('backup_reminder') ?? 14,
      sortMode: SortMode.values.asNameMap()[p.getString('sort_mode')] ?? SortMode.updated,
    );
  }

  void setThemeMode(ThemeMode m) {
    _p.setInt('theme_mode', m.index);
    state = state.copyWith(themeMode: m);
  }

  void setBiometric(bool v) {
    _p.setBool('biometric', v);
    state = state.copyWith(biometricEnabled: v);
  }

  void setAutoLock(int seconds) {
    _p.setInt('auto_lock', seconds);
    state = state.copyWith(autoLockSeconds: seconds);
  }

  void setIdleLock(int minutes) {
    _p.setInt('idle_lock', minutes);
    state = state.copyWith(idleLockMinutes: minutes);
  }

  void setClipboardClear(int seconds) {
    _p.setInt('clipboard_clear', seconds);
    state = state.copyWith(clipboardClearSeconds: seconds);
  }

  void setSecureScreen(bool v) {
    _p.setBool('secure_screen', v);
    state = state.copyWith(secureScreen: v);
  }

  void setPrivacyCover(bool v) {
    _p.setBool('privacy_cover', v);
    state = state.copyWith(privacyCover: v);
  }

  void setSortMode(SortMode m) {
    _p.setString('sort_mode', m.name);
    state = state.copyWith(sortMode: m);
  }

  void setBackupReminder(int days) {
    _p.setInt('backup_reminder', days);
    state = state.copyWith(backupReminderDays: days);
  }

  /// 记录一次解锁失败。连续 5 次后开始指数退避：30 秒、1 分钟、2 分钟……最长 1 小时。
  void recordFailure() {
    final n = state.failedAttempts + 1;
    DateTime? until;
    if (n >= 5) {
      final seconds = (30 * (1 << (n - 5).clamp(0, 7))).clamp(30, 3600);
      until = DateTime.now().add(Duration(seconds: seconds));
      _p.setInt('lockout_until', until.millisecondsSinceEpoch);
    }
    _p.setInt('failed_attempts', n);
    state = state.copyWith(failedAttempts: n, lockoutUntil: () => until ?? state.lockoutUntil);
  }

  void resetFailures() {
    _p.remove('failed_attempts');
    _p.remove('lockout_until');
    state = state.copyWith(failedAttempts: 0, lockoutUntil: () => null);
  }

  /// 删除保险库时恢复默认设置。
  Future<void> resetAll() async {
    final theme = state.themeMode;
    await _p.clear();
    await _p.setInt('theme_mode', theme.index);
    state = AppSettings(themeMode: theme);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
