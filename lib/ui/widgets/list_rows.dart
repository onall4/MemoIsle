import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/dates.dart';
import '../../core/util/markdown.dart';
import '../../data/models/record_view.dart';
import 'attachment_image.dart';
import 'common.dart';

/// 文件夹行：名称 + 里面有什么。
class FolderTile extends StatelessWidget {
  const FolderTile({super.key, required this.folder, required this.onTap, this.onLongPress, this.path});

  final FolderView folder;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// 搜索结果中显示所在位置（代替内容数量）。
  final String? path;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final parts = [
      if (folder.folderCount > 0) '${folder.folderCount} 个文件夹',
      if (folder.recordCount > 0) '${folder.recordCount} 条记录',
    ];
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 12),
      leading: Icon(Icons.folder_outlined, color: cs.onSurfaceVariant),
      title: Row(
        children: [
          Flexible(child: Text(folder.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (folder.row.pinned) ...[const SizedBox(width: 6), Icon(Icons.push_pin, size: 13, color: cs.onSurfaceVariant)],
        ],
      ),
      subtitle: Text(
        path ?? (parts.isEmpty ? '空' : parts.join('，')),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

/// 记录行：标题、能帮你认出它的一行，右侧是最常用的操作（复制密码）或缩略图 / 时间。
class RecordTile extends ConsumerWidget {
  const RecordTile({super.key, required this.record, required this.onTap, this.onLongPress, this.path, this.highlight});

  final RecordView record;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? path;
  final String? highlight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final password = record.fields.primaryPassword;
    final (done, total) = Md.taskCount(record.body);
    final icon = password != null
        ? Icons.key_outlined
        : total > 0
            ? Icons.checklist
            : Icons.description_outlined;

    final second = [
      if (path != null && path!.isNotEmpty) path!,
      if (total > 0) '待办 $done/$total',
      if (record.preview.isNotEmpty) record.preview,
    ].join('  ·  ');

    Widget trailing;
    if (password != null) {
      trailing = IconButton(
        tooltip: '复制密码',
        icon: const Icon(Icons.content_copy_outlined, size: 20),
        onPressed: () => copyText(context, password, label: '密码'),
      );
    } else if (record.coverUid != null) {
      trailing = SizedBox(
        width: 40,
        height: 40,
        child: AttachmentImage(uid: record.coverUid!, cacheWidth: 40, borderRadius: BorderRadius.circular(6)),
      );
    } else {
      trailing = Text(
        Dates.short(record.row.updatedAt),
        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      );
    }

    return ListTile(
      contentPadding: EdgeInsets.only(left: 16, right: password != null ? 4 : 16),
      leading: Icon(icon, color: cs.onSurfaceVariant),
      title: Row(
        children: [
          Flexible(child: Highlighted(record.displayTitle, highlight, maxLines: 1)),
          if (record.pinned) ...[const SizedBox(width: 6), Icon(Icons.push_pin, size: 13, color: cs.onSurfaceVariant)],
        ],
      ),
      subtitle: second.isEmpty ? null : Highlighted(second, highlight, maxLines: 1),
      trailing: trailing,
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

/// 搜索关键词高亮。
class Highlighted extends StatelessWidget {
  const Highlighted(this.text, this.query, {super.key, this.style, this.maxLines});
  final String text;
  final String? query;
  final TextStyle? style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final terms = (query ?? '').trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (terms.isEmpty) return Text(text, style: style, maxLines: maxLines, overflow: TextOverflow.ellipsis);
    final cs = Theme.of(context).colorScheme;
    final lower = text.toLowerCase();
    var display = text;
    final first = terms.map((t) => lower.indexOf(t.toLowerCase())).where((i) => i >= 0).fold<int?>(
          null,
          (a, b) => a == null || b < a ? b : a,
        );
    // 让命中位置出现在可见范围内。
    if (first != null && first > 24) display = '…${text.substring(first - 10)}';
    final dl = display.toLowerCase();
    final spans = <TextSpan>[];
    var i = 0;
    while (i < display.length) {
      var next = -1;
      var len = 0;
      for (final t in terms) {
        final idx = dl.indexOf(t.toLowerCase(), i);
        if (idx >= 0 && (next < 0 || idx < next)) {
          next = idx;
          len = t.length;
        }
      }
      if (next < 0) {
        spans.add(TextSpan(text: display.substring(i)));
        break;
      }
      if (next > i) spans.add(TextSpan(text: display.substring(i, next)));
      spans.add(TextSpan(
        text: display.substring(next, next + len),
        style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600),
      ));
      i = next + len;
    }
    return Text.rich(TextSpan(children: spans), style: style, maxLines: maxLines, overflow: TextOverflow.ellipsis);
  }
}
