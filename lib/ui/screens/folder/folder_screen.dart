import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/db/database.dart';
import '../../../data/models/record_view.dart';
import '../../../data/repositories/record_repository.dart';
import '../../../state/providers.dart';
import '../../../state/session.dart';
import '../../../state/settings.dart';
import '../../nav.dart';
import '../../widgets/common.dart';
import '../../widgets/list_rows.dart';
import '../settings/audit_screen.dart';
import '../settings/backup_screen.dart';
import '../settings/settings_screen.dart';
import 'folder_picker.dart';

/// 文件夹浏览：像资源管理器一样，先列子文件夹，再列记录。根目录（[folderId] 为空）就是应用首页。
class FolderScreen extends ConsumerStatefulWidget {
  const FolderScreen({super.key, this.folderId});
  final int? folderId;

  @override
  ConsumerState<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends ConsumerState<FolderScreen> {
  bool get _isRoot => widget.folderId == null;

  @override
  void initState() {
    super.initState();
    if (_isRoot) WidgetsBinding.instance.addPostFrameCallback((_) => _consumePending());
  }

  /// 桌面快捷方式启动后要做的事（只在根目录处理）。
  void _consumePending() {
    final action = ref.read(pendingActionProvider.notifier).take();
    if (action == null || !mounted) return;
    switch (action) {
      case 'new_record':
        Nav.newRecord(context);
      case 'search':
        Nav.search(context);
    }
  }

  RecordRepository get _repo => ref.read(repoProvider);

  Future<void> _newFolder() async {
    final name = await promptText(context, title: '新建文件夹', hint: '名称', confirmText: '创建');
    if (name == null) return;
    await _repo.createFolder(name, parentId: widget.folderId);
  }

  Future<void> _renameFolder(FolderRow f) async {
    final name = await promptText(context, title: '重命名', initial: f.name);
    if (name != null && name != f.name) await _repo.renameFolder(f.id, name);
  }

  Future<void> _moveFolder(FolderRow f) async {
    final all = ref.read(folderMapProvider).value ?? const <int, FolderRow>{};
    final choice = await pickFolder(
      context,
      exclude: RecordRepository.subtree(f.id, all.values),
      current: f.parentId,
    );
    if (choice == null) return;
    try {
      await _repo.moveFolder(f.id, choice.id);
      if (mounted) showSnack(context, '已移动');
    } on FolderException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  Future<void> _deleteFolder(FolderRow f) async {
    final n = await _repo.countRecordsInSubtree(f.id);
    if (!mounted) return;
    final ok = await confirm(
      context,
      title: '删除“${f.name}”？',
      message: n == 0 ? '文件夹会移到回收站。' : '文件夹和其中的 $n 条记录会一起移到回收站，30 天内可以恢复。',
      confirmText: '删除',
      destructive: true,
    );
    if (!ok) return;
    await _repo.deleteFolder(f.id);
    if (mounted && f.id == widget.folderId) Navigator.of(context).pop();
  }

  Future<void> _folderActions(FolderRow f) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(f.name)),
            ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('重命名'), onTap: () => Navigator.pop(ctx, 'rename')),
            ListTile(leading: const Icon(Icons.drive_file_move_outlined), title: const Text('移动到…'), onTap: () => Navigator.pop(ctx, 'move')),
            ListTile(
              leading: const Icon(Icons.push_pin_outlined),
              title: Text(f.pinned ? '取消置顶' : '置顶'),
              onTap: () => Navigator.pop(ctx, 'pin'),
            ),
            ListTile(leading: const Icon(Icons.delete_outline), title: const Text('删除'), onTap: () => Navigator.pop(ctx, 'delete')),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    switch (r) {
      case 'rename':
        await _renameFolder(f);
      case 'move':
        await _moveFolder(f);
      case 'pin':
        await _repo.setFolderPinned(f.id, !f.pinned);
      case 'delete':
        await _deleteFolder(f);
    }
  }

  Future<void> _recordActions(RecordView r) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(r.displayTitle)),
            ListTile(leading: const Icon(Icons.drive_file_move_outlined), title: const Text('移动到…'), onTap: () => Navigator.pop(ctx, 'move')),
            ListTile(
              leading: const Icon(Icons.push_pin_outlined),
              title: Text(r.pinned ? '取消置顶' : '置顶'),
              onTap: () => Navigator.pop(ctx, 'pin'),
            ),
            ListTile(leading: const Icon(Icons.delete_outline), title: const Text('删除'), onTap: () => Navigator.pop(ctx, 'delete')),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    switch (action) {
      case 'move':
        if (!mounted) return;
        final choice = await pickFolder(context, current: r.folderId);
        if (choice != null) await _repo.moveRecord(r.id, choice.id);
      case 'pin':
        await _repo.setPinned(r.id, !r.pinned);
      case 'delete':
        final repo = _repo;
        await repo.moveToTrash(r.id);
        if (mounted) {
          showSnack(context, '已移到回收站', action: SnackBarAction(label: '撤销', onPressed: () => repo.restoreRecord(r.id)));
        }
    }
  }

  Future<void> _chooseSort() async {
    final current = ref.read(settingsProvider).sortMode;
    final m = await showModalBottomSheet<SortMode>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('记录排序')),
            for (final s in SortMode.values)
              ListTile(
                title: Text(s.label),
                trailing: s == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, s),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (m != null) ref.read(settingsProvider.notifier).setSortMode(m);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(pendingActionProvider, (_, next) {
      if (next != null && _isRoot) _consumePending();
    });

    final folderMap = ref.watch(folderMapProvider).value;
    final chain = folderMap == null ? const <FolderRow>[] : folderChain(widget.folderId, folderMap);
    final self = _isRoot || chain.isEmpty ? null : chain.last;
    // 当前文件夹已被删除（例如在别处删掉了）：返回上一级。
    if (!_isRoot && folderMap != null && self == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
    }

    final folders = ref.watch(foldersInProvider(widget.folderId)).value;
    final records = ref.watch(recordsInProvider(widget.folderId)).value;
    final sort = ref.watch(settingsProvider.select((s) => s.sortMode));

    return Scaffold(
      appBar: AppBar(
        title: Text(_isRoot ? 'MemoIsle' : (self?.name ?? '')),
        actions: [
          IconButton(tooltip: '搜索', icon: const Icon(Icons.search), onPressed: () => Nav.search(context)),
          IconButton(tooltip: '新建文件夹', icon: const Icon(Icons.create_new_folder_outlined), onPressed: _newFolder),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'sort':
                  await _chooseSort();
                case 'rename':
                  await _renameFolder(self!);
                case 'move':
                  await _moveFolder(self!);
                case 'delete':
                  await _deleteFolder(self!);
                case 'settings':
                  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
                case 'lock':
                  await ref.read(sessionProvider.notifier).lock();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'sort', child: Text('排序：${sort.label}')),
              if (self != null) ...[
                const PopupMenuItem(value: 'rename', child: Text('重命名文件夹')),
                const PopupMenuItem(value: 'move', child: Text('移动文件夹…')),
                const PopupMenuItem(value: 'delete', child: Text('删除文件夹')),
              ],
              const PopupMenuItem(value: 'lock', child: Text('锁定')),
              const PopupMenuItem(value: 'settings', child: Text('设置')),
            ],
          ),
        ],
        bottom: chain.isEmpty ? null : _Breadcrumb(chain: chain),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '新建记录',
        onPressed: () => Nav.newRecord(context, folderId: widget.folderId),
        child: const Icon(Icons.add),
      ),
      body: folders == null || records == null
          ? const SizedBox.shrink()
          : CustomScrollView(
              slivers: [
                if (_isRoot) const SliverToBoxAdapter(child: _RootNotices()),
                SliverList.list(children: [
                  for (final f in folders)
                    FolderTile(
                      folder: f,
                      onTap: () => Nav.openFolder(context, f.id),
                      onLongPress: () => _folderActions(f.row),
                    ),
                ]),
                if (folders.isNotEmpty && records.isNotEmpty)
                  const SliverToBoxAdapter(child: Divider(indent: 16, endIndent: 16)),
                SliverList.list(children: [
                  for (final r in records)
                    RecordTile(
                      record: r,
                      onTap: () => Nav.openRecord(context, r.id),
                      onLongPress: () => _recordActions(r),
                    ),
                ]),
                if (folders.isEmpty && records.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      _isRoot
                          ? '还没有内容。\n点右下角的 + 写一条记录，点右上角的文件夹图标新建文件夹来分类。'
                          : '这个文件夹是空的。',
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 88)),
              ],
            ),
    );
  }
}

/// 路径：根目录 › 工作 › 账号。点任一级跳回去。路径过长时自动滚到最末一级。
class _Breadcrumb extends StatefulWidget implements PreferredSizeWidget {
  const _Breadcrumb({required this.chain});
  final List<FolderRow> chain;

  @override
  Size get preferredSize => const Size.fromHeight(36);

  @override
  State<_Breadcrumb> createState() => _BreadcrumbState();
}

class _BreadcrumbState extends State<_Breadcrumb> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final chain = widget.chain;
    Widget seg(String name, int? id, {bool last = false}) => InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: last ? null : () => Nav.popToFolder(context, id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Text(name, style: last ? style?.copyWith(color: cs.onSurface) : style),
          ),
        );
    return SizedBox(
      width: double.infinity,
      height: 36,
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            seg('根目录', null),
            for (var i = 0; i < chain.length; i++) ...[
              Icon(Icons.chevron_right, size: 16, color: cs.onSurfaceVariant),
              seg(chain[i].name, chain[i].id, last: i == chain.length - 1),
            ],
          ],
        ),
      ),
    );
  }
}

/// 根目录顶部的提醒：只在确实需要处理时出现。
class _RootNotices extends ConsumerWidget {
  const _RootNotices();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final notices = <Widget>[];

    final audit = ref.watch(auditProvider).value;
    if (audit != null && audit.issueCount > 0) {
      notices.add(_notice(
        context,
        Icons.warning_amber_rounded,
        cs.error,
        '${audit.issueCount} 条记录的密码需要处理',
        () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AuditScreen())),
      ));
    }

    final days = ref.watch(settingsProvider.select((s) => s.backupReminderDays));
    final last = ref.watch(lastBackupProvider);
    final stats = ref.watch(statsProvider).value;
    if (days > 0 && last.hasValue && stats != null && stats.records >= 3) {
      final at = last.value;
      if (at == null || DateTime.now().difference(at).inDays >= days) {
        notices.add(_notice(
          context,
          Icons.inventory_2_outlined,
          cs.onSurfaceVariant,
          at == null ? '还没有备份过' : '已 ${DateTime.now().difference(at).inDays} 天没有备份',
          () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupScreen())),
        ));
      }
    }
    if (notices.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(children: notices),
    );
  }

  Widget _notice(BuildContext context, IconData icon, Color color, String text, VoidCallback onTap) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
        child: ListTile(
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          leading: Icon(icon, color: color, size: 20),
          title: Text(text),
          trailing: Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
          onTap: onTap,
        ),
      ),
    );
  }
}
