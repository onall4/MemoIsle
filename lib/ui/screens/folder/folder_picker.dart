import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/database.dart';
import '../../../state/providers.dart';

/// 选择结果；[id] 为空表示根目录。取消时整个结果为 null。
class FolderChoice {
  const FolderChoice(this.id);
  final int? id;
}

/// 以树形列出所有文件夹，选择移动目标。[exclude] 中的文件夹（例如被移动的文件夹及其子孙）不可选。
Future<FolderChoice?> pickFolder(
  BuildContext context, {
  Set<int> exclude = const {},
  int? current,
  String title = '移动到',
}) =>
    Navigator.of(context).push<FolderChoice>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _FolderPicker(exclude: exclude, current: current, title: title),
    ));

class _FolderPicker extends ConsumerWidget {
  const _FolderPicker({required this.exclude, required this.current, required this.title});
  final Set<int> exclude;
  final int? current;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final folders = ref.watch(folderMapProvider).value ?? const <int, FolderRow>{};
    final children = <int?, List<FolderRow>>{};
    for (final f in folders.values) {
      children.putIfAbsent(f.parentId, () => []).add(f);
    }
    for (final l in children.values) {
      l.sort((a, b) => a.name.compareTo(b.name));
    }
    final rows = <(FolderRow, int)>[];
    void walk(int? parent, int depth) {
      for (final f in children[parent] ?? const <FolderRow>[]) {
        rows.add((f, depth));
        walk(f.id, depth + 1);
      }
    }

    walk(null, 1);
    final cs = Theme.of(context).colorScheme;

    Widget tile(String name, int? id, int depth, {bool root = false}) {
      final disabled = (id != null && exclude.contains(id)) || id == current;
      return ListTile(
        enabled: !disabled,
        contentPadding: EdgeInsets.only(left: 16.0 + depth * 20, right: 16),
        leading: Icon(root ? Icons.home_outlined : Icons.folder_outlined),
        title: Text(name),
        trailing: id == current ? Text('当前位置', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)) : null,
        onTap: disabled ? null : () => Navigator.pop(context, FolderChoice(id)),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        children: [
          tile('根目录', null, 0, root: true),
          for (final (f, depth) in rows) tile(f.name, f.id, depth),
        ],
      ),
    );
  }
}
