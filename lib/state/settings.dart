import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/repositories/record_repository.dart';

/// 在 main() 中注入。
final sharedPrefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError());

/// 应用偏好。
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.backupReminderDays = 14,
    this.sortMode = SortMode.updated,
  });

  final ThemeMode themeMode;
  /// 多少天未备份时提醒；0 表示不提醒。
  final int backupReminderDays;

  /// 文件夹中记录的排序方式。
  final SortMode sortMode;

  static const reminderOptions = <int, String>{0: '不提醒', 7: '每 7 天', 14: '每 14 天', 30: '每 30 天'};

  AppSettings copyWith({
    ThemeMode? themeMode,
    int? backupReminderDays,
    SortMode? sortMode,
  }) =>
      AppSettings(
        themeMode: themeMode ?? this.themeMode,
        backupReminderDays: backupReminderDays ?? this.backupReminderDays,
        sortMode: sortMode ?? this.sortMode,
      );
}

class SettingsNotifier extends Notifier<AppSettings> {
  SharedPreferences get _p => ref.read(sharedPrefsProvider);

  @override
  AppSettings build() {
    final p = ref.watch(sharedPrefsProvider);
    return AppSettings(
      themeMode: ThemeMode.values[(p.getInt('theme_mode') ?? 0).clamp(0, 2)],
      backupReminderDays: p.getInt('backup_reminder') ?? 14,
      sortMode: SortMode.values.asNameMap()[p.getString('sort_mode')] ?? SortMode.updated,
    );
  }

  void setThemeMode(ThemeMode m) {
    _p.setInt('theme_mode', m.index);
    state = state.copyWith(themeMode: m);
  }

  void setSortMode(SortMode m) {
    _p.setString('sort_mode', m.name);
    state = state.copyWith(sortMode: m);
  }

  void setBackupReminder(int days) {
    _p.setInt('backup_reminder', days);
    state = state.copyWith(backupReminderDays: days);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
