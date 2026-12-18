import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/util/dates.dart';
import '../../../data/models/record_view.dart';
import '../../../data/repositories/record_repository.dart';
import '../../../state/providers.dart';
import '../../../state/session.dart';
import '../../widgets/common.dart';

class TrashScreen extends ConsumerWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(trashProvider);
    final repo = ref.read(repoProvider);
    final cs = Theme.of(context).colorScheme;

    Future<void> purge(TrashItem i) async {
      final ok = await confirm(
        context,
        title: '永久删除“${i.name}”？',
        message: i.folder != null && i.recordCount > 0 ? '其中的 ${i.recordCount} 条记录也会被删除。无法恢复。' : '无法恢复。',
        confirmText: '删除',
        destructive: true,
      );
      if (!ok) return;
      if (i.folder != null) {
        await repo.purgeFolder(i.folder!.id);
      } else {
        await repo.purgeRecord(i.record!.id);
      }
    }

    Future<void> restore(TrashItem i) async {
      if (i.folder != null) {
        await repo.restoreFolder(i.folder!.id);
      } else {
        await repo.restoreRecord(i.record!.id);
      }
      if (context.mounted) showSnack(context, '已恢复“${i.name}”');
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('回收站'),
        actions: [
          if ((items.value ?? const []).isNotEmpty)
            TextButton(
              onPressed: () async {
                final ok = await confirm(
                  context,
                  title: '清空回收站？',
                  message: '其中的文件夹、记录和照片将被永久删除，无法恢复。',
                  confirmText: '清空',
                  destructive: true,
                );
                if (ok) await repo.emptyTrash();
              },
              child: Text('清空', style: TextStyle(color: cs.error)),
            ),
        ],
      ),
      body: AsyncBody(
        value: items,
        builder: (list) => list.isEmpty
            ? const EmptyState('回收站是空的。删除的内容会在这里保留 30 天。')
            : ListView.builder(
                itemCount: list.length,
                itemBuilder: (_, i) {
                  final it = list[i];
                  final deleted = it.deletedAt.toLocal();
                  final left = RecordRepository.trashRetention.inDays - DateTime.now().difference(deleted).inDays;
                  return ListTile(
                    leading: Icon(it.folder != null ? Icons.folder_outlined : Icons.description_outlined),
                    title: Text(it.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text([
                      if (it.folder != null && it.recordCount > 0) '含 ${it.recordCount} 条记录',
                      '${Dates.relative(deleted)}删除',
                      '${left.clamp(0, 30)} 天后清除',
                    ].join('，')),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(tooltip: '恢复', icon: const Icon(Icons.restore), onPressed: () => restore(it)),
                        IconButton(tooltip: '永久删除', icon: const Icon(Icons.delete_forever_outlined), onPressed: () => purge(it)),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}
