import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../../data/models/record_view.dart';
import '../../state/providers.dart';
import '../../state/session.dart';
import '../nav.dart';
import '../widgets/common.dart';
import '../widgets/list_rows.dart';

/// 搜索全部文件夹与记录（在加密数据库内的全文索引上执行，完全离线）。
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _c = TextEditingController();
  Timer? _debounce;
  List<FolderRow> _folders = const [];
  List<RecordView>? _records;
  int _seq = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), _run);
  }

  Future<void> _run() async {
    final q = _c.text.trim();
    if (q.isEmpty) {
      setState(() {
        _records = null;
        _folders = const [];
      });
      return;
    }
    final seq = ++_seq;
    final repo = ref.read(repoProvider);
    final folders = await repo.searchFolders(q);
    final records = await repo.search(q);
    if (!mounted || seq != _seq) return;
    setState(() {
      _folders = folders;
      _records = records;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final map = ref.watch(folderMapProvider).value ?? const <int, FolderRow>{};
    final q = _c.text;
    final records = _records;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          enableIMEPersonalizedLearning: false,
          controller: _c,
          autofocus: true,
          onChanged: _onChanged,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _run(),
          decoration: InputDecoration(
            hintText: '搜索标题、正文、字段、文件夹',
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            suffixIcon: q.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _c.clear();
                      _run();
                    },
                  ),
          ),
        ),
      ),
      body: records == null
          ? const EmptyState('支持中文任意片段，多个关键词用空格分开。\n密码等隐藏字段不会被搜索到。')
          : records.isEmpty && _folders.isEmpty
              ? const EmptyState('没有找到')
              : ListView(
                  children: [
                    for (final f in _folders)
                      FolderTile(
                        folder: FolderView(row: f, folderCount: 0, recordCount: 0),
                        path: folderPath(f.parentId, map).isEmpty ? '根目录' : folderPath(f.parentId, map),
                        onTap: () => Nav.openFolder(context, f.id),
                      ),
                    if (_folders.isNotEmpty && records.isNotEmpty) Divider(color: cs.outlineVariant),
                    for (final r in records)
                      RecordTile(
                        record: r,
                        highlight: q,
                        path: folderPath(r.folderId, map).isEmpty ? '根目录' : folderPath(r.folderId, map),
                        onTap: () => Nav.openRecord(context, r.id),
                      ),
                  ],
                ),
    );
  }
}
