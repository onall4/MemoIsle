import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/database.dart';
import '../../../data/models/record_view.dart';
import '../../../state/providers.dart';
import '../../nav.dart';
import '../../widgets/common.dart';

/// 密码检查：列出所有"密码"字段中的弱密码、重复使用、一年以上未更换。完全在本机离线进行。
class AuditScreen extends ConsumerWidget {
  const AuditScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final map = ref.watch(folderMapProvider).value ?? const <int, FolderRow>{};
    return Scaffold(
      appBar: AppBar(title: const Text('密码检查')),
      body: AsyncBody(
        value: ref.watch(auditProvider),
        builder: (r) {
          if (r.total == 0) return const EmptyState('还没有任何“密码”类型的字段。');
          Widget tile(PasswordRef p) {
            final path = folderPath(p.record.folderId, map);
            return ListTile(
              title: Text(p.record.displayTitle),
              subtitle: Text([if (path.isNotEmpty) path, p.field.displayLabel].join('  ·  ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Nav.openRecord(context, p.record.id),
            );
          }

          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  r.issueCount == 0 ? '共 ${r.total} 个密码，没有发现问题。' : '共 ${r.total} 个密码，${r.issueCount} 条记录需要处理。',
                ),
              ),
              SectionHeader('弱密码（${r.weak.length}）'),
              if (r.weak.isEmpty) const _None() else ...r.weak.map(tile),
              SectionHeader('重复使用（${r.reusedCount}）'),
              if (r.reused.isEmpty)
                const _None()
              else
                for (var i = 0; i < r.reused.length; i++) ...[
                  if (i > 0) const Divider(indent: 16),
                  ...r.reused[i].map(tile),
                ],
              SectionHeader('一年以上未更换（${r.old.length}）'),
              if (r.old.isEmpty) const _None() else ...r.old.map(tile),
            ],
          );
        },
      ),
    );
  }
}

class _None extends StatelessWidget {
  const _None();
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text('无', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}
