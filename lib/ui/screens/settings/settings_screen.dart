import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/dates.dart';
import '../../../state/providers.dart';
import '../../../state/settings.dart';
import '../../widgets/common.dart';
import 'about_screen.dart';
import 'backup_screen.dart';
import 'trash_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final lastBackup = ref.watch(lastBackupProvider).value;
    final trash = ref.watch(trashProvider).value?.length ?? 0;
    final stats = ref.watch(statsProvider).value;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.inventory_2_outlined),
            title: const Text('备份、导入与导出'),
            subtitle: Text(
              lastBackup == null ? '还没有备份过' : '上次备份：${Dates.dateTime(lastBackup)}',
              style: lastBackup == null ? TextStyle(color: cs.error) : null,
            ),
            onTap: () => _push(context, const BackupScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('回收站'),
            subtitle: Text(trash == 0 ? '空' : '$trash 项，30 天后自动清除'),
            onTap: () => _push(context, const TrashScreen()),
          ),
          const Divider(),
          const SectionHeader('外观'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: SegmentedButton<ThemeMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: ThemeMode.system, label: Text('跟随系统')),
                ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
                ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
              ],
              selected: {settings.themeMode},
              onSelectionChanged: (s) => ref.read(settingsProvider.notifier).setThemeMode(s.first),
            ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('关于'),
            subtitle: stats == null ? null : Text('${stats.folders} 个文件夹，${stats.records} 条记录，${stats.attachments} 张照片'),
            onTap: () => _push(context, const AboutScreen()),
          ),
        ],
      ),
    );
  }
}
