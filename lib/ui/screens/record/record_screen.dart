import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/privacy_channel.dart';
import '../../../core/util/dates.dart';
import '../../../data/db/database.dart';
import '../../../data/models/record_field.dart';
import '../../../data/models/record_view.dart';
import '../../../data/repositories/record_repository.dart';
import '../../../state/providers.dart';
import '../../../state/session.dart';
import '../../editor/format_toolbar.dart';
import '../../editor/md_editing.dart';
import '../../editor/md_view.dart';
import '../../widgets/common.dart';
import '../folder/folder_picker.dart';
import 'fields.dart';
import 'photos.dart';

/// 一条记录。已有记录先以阅读模式打开（隐藏 Markdown 标记、可直接勾选待办），
/// 点正文或"编辑"进入编辑；新记录直接进入编辑。编辑中自动保存，没有"保存"按钮。
class RecordScreen extends ConsumerStatefulWidget {
  const RecordScreen({super.key, this.id, this.folderId});

  /// 为空表示新建。
  final int? id;

  /// 新建时所在的文件夹。
  final int? folderId;

  @override
  ConsumerState<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends ConsumerState<RecordScreen> {
  final _title = TextEditingController();
  final _body = MarkdownController();
  final _undo = UndoHistoryController();
  final _bodyFocus = FocusNode();
  final _fields = <FieldEdit>[];
  List<FieldHistoryItem> _history = const [];
  List<AttachmentDraft> _attachments = [];

  int? _id;
  String? _uid;
  int? _folderId;
  bool _pinned = false;
  bool _editing = false;
  bool _loading = true;
  bool _dirty = false;
  Timer? _debounce;
  Future<void> _saving = Future.value();
  late final AppLifecycleListener _lifecycle;

  /// 页面关闭后仍可能有一次收尾保存，因此提前取得仓库引用，而不是在保存时通过 ref 读取。
  late final RecordRepository _repo;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(repoProvider);
    _id = widget.id;
    _folderId = widget.folderId;
    _lifecycle = AppLifecycleListener(onHide: _flush);
    _load();
  }

  Future<void> _load() async {
    if (_id != null) {
      final repo = _repo;
      final r = await repo.getRecord(_id!);
      if (r != null) {
        _uid = r.row.uid;
        _folderId = r.folderId;
        _pinned = r.pinned;
        _title.text = r.title;
        _body.text = r.body;
        _fields.addAll(r.fields.fields.map(FieldEdit.new));
        _history = r.fields.history;
        _attachments = (await repo.getAttachments(_id!)).map(AttachmentDraft.existing).toList();
      }
    } else {
      _editing = true;
    }
    _title.addListener(_changed);
    _body.addListener(_bodyChanged);
    if (!mounted) return;
    setState(() => _loading = false);
    if (_editing) _bodyFocus.requestFocus();
  }

  String _lastBody = '';
  void _bodyChanged() {
    if (_body.text == _lastBody) return; // 只是光标移动
    _lastBody = _body.text;
    _changed();
  }

  void _changed() {
    if (!_editing) return;
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), _flush);
  }

  RecordDraft _draft() => RecordDraft(
        id: _id,
        uid: _uid,
        folderId: _folderId,
        title: _title.text,
        body: _body.text,
        fields: RecordFields(fields: _fields.map((f) => f.toField()).toList(), history: _history),
        pinned: _pinned,
        attachments: _attachments,
      );

  /// 保存当前内容（串行执行，避免并发写入）。新记录在有内容之前不会创建。
  Future<void> _flush() {
    _debounce?.cancel();
    if (!_dirty) return _saving;
    _dirty = false;
    _saving = _saving.then((_) async {
      // 在执行时才组装草稿：前一次保存可能刚刚创建了记录（_id 已更新）。
      final draft = _draft();
      if (draft.isEmpty && _id == null) return;
      final repo = _repo;
      final id = await repo.save(draft);
      _id = id;
      final saved = await repo.getRecord(id);
      _uid ??= saved?.row.uid;
      _history = saved?.fields.history ?? _history;
      // 新附件已写入，改为"已有附件"，避免重复保存。
      final atts = await repo.getAttachments(id);
      if (_attachments.any((a) => a.bytes != null)) {
        _attachments = atts.map(AttachmentDraft.existing).toList();
      }
    }).catchError((Object e) {
      _dirty = true;
      if (mounted) showSnack(context, '保存失败：$e');
    });
    return _saving;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _lifecycle.dispose();
    _title.dispose();
    _body.dispose();
    _undo.dispose();
    _bodyFocus.dispose();
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _finishEditing() async {
    FocusScope.of(context).unfocus();
    await _flush();
    if (!mounted) return;
    if (_id == null) {
      Navigator.of(context).pop(); // 空的新记录：直接离开，不留下空白记录
      return;
    }
    setState(() => _editing = false);
  }

  void _startEditing({bool focusBody = true}) {
    setState(() => _editing = true);
    if (focusBody) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _bodyFocus.requestFocus();
        _body.selection = TextSelection.collapsed(offset: _body.text.length);
      });
    }
  }

  Future<void> _toggleTask(int line) async {
    if (_id == null) return;
    HapticFeedback.selectionClick();
    final next = MdActions.toggleTaskAtLine(_body.text, line);
    _lastBody = next;
    _body.text = next;
    setState(() {});
    await _repo.updateBody(_id!, next);
  }

  Future<void> _addFields() async {
    final added = await pickFieldsToAdd(context);
    if (added == null || added.isEmpty) return;
    setState(() => _fields.addAll(added.map(FieldEdit.new)));
    _changed();
  }

  Future<void> _addPhotos() async {
    final picked = await pickPhotos(context);
    if (picked.isEmpty || !mounted) return;
    setState(() => _attachments = [..._attachments, ...picked]);
    _changed();
  }

  Future<void> _move() async {
    await _flush();
    if (!mounted) return;
    final choice = await pickFolder(context, current: _folderId);
    if (choice == null || _id == null) return;
    await _repo.moveRecord(_id!, choice.id);
    setState(() => _folderId = choice.id);
    if (mounted) showSnack(context, '已移动');
  }

  Future<void> _delete() async {
    await _flush();
    if (_id == null) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final repo = _repo;
    final id = _id!;
    await repo.moveToTrash(id);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(
      content: const Text('已移到回收站'),
      action: SnackBarAction(label: '撤销', onPressed: () => repo.restoreRecord(id)),
    ));
  }

  Future<void> _menu(String v) async {
    switch (v) {
      case 'pin':
        setState(() => _pinned = !_pinned);
        if (_id != null) {
          await _repo.setPinned(_id!, _pinned);
        } else {
          _changed();
        }
      case 'move':
        await _move();
      case 'copy':
        await PrivacyChannel.copy([_title.text.trim(), _body.text.trim()].where((s) => s.isNotEmpty).join('\n\n'));
        if (mounted) showSnack(context, '已复制标题和正文');
      case 'delete':
        await _delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final folders = ref.watch(folderMapProvider).value ?? const <int, FolderRow>{};
    final path = folderPath(_folderId, folders);

    return PopScope(
      canPop: !_editing || !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) {
          unawaited(_flush());
          return;
        }
        await _flush();
        if (context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(path.isEmpty ? '根目录' : path, style: Theme.of(context).textTheme.bodyMedium),
          actions: [
            if (_editing)
              TextButton(onPressed: _finishEditing, child: const Text('完成'))
            else
              IconButton(tooltip: '编辑', icon: const Icon(Icons.edit_outlined), onPressed: _startEditing),
            PopupMenuButton<String>(
              onSelected: _menu,
              itemBuilder: (_) => [
                PopupMenuItem(value: 'pin', child: Text(_pinned ? '取消置顶' : '置顶')),
                const PopupMenuItem(value: 'move', child: Text('移动到…')),
                const PopupMenuItem(value: 'copy', child: Text('复制正文')),
                const PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _editing
                ? _buildEditor(context)
                : _buildReader(context),
      ),
    );
  }

  Widget _buildReader(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final record = _id == null ? null : ref.watch(recordProvider(_id!)).value;
    final atts = _id == null ? const <AttachmentRow>[] : (ref.watch(attachmentsProvider(_id!)).value ?? const []);
    final fields = record?.fields ?? RecordFields(fields: _fields.map((f) => f.toField()).toList(), history: _history);
    final body = record?.body ?? _body.text;
    final title = record?.title ?? _title.text;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
      children: [
        if (title.trim().isNotEmpty) ...[
          SelectableText(title, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
        ],
        if (fields.fields.any((f) => f.value.trim().isNotEmpty)) ...[
          FieldsView(fields: fields),
          const SizedBox(height: 16),
        ],
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _startEditing,
          child: body.trim().isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text('点这里添加正文', style: TextStyle(color: cs.onSurfaceVariant)),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 120),
                  child: MarkdownView(body, onToggleTask: _toggleTask),
                ),
        ),
        if (atts.isNotEmpty) ...[const SizedBox(height: 16), PhotoGrid(attachments: atts)],
        if (record != null) ...[
          const SizedBox(height: 28),
          Text(
            '修改于 ${Dates.dateTime(record.row.updatedAt)}　创建于 ${Dates.dateTime(record.row.createdAt)}',
            style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

  Widget _buildEditor(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    InputDecoration bare(String hint) => InputDecoration(
          hintText: hint,
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        );

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
            children: [
              TextField(
                enableIMEPersonalizedLearning: false,
                controller: _title,
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => _bodyFocus.requestFocus(),
                decoration: bare('标题'),
              ),
              const SizedBox(height: 12),
              for (final f in _fields)
                FieldEditRow(
                  key: ObjectKey(f),
                  edit: f,
                  onChanged: _changed,
                  onRemove: () {
                    setState(() => _fields.remove(f));
                    f.dispose();
                    _changed();
                  },
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: cs.onSurfaceVariant, padding: EdgeInsets.zero),
                  onPressed: _addFields,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加字段（用户名、密码、网址…）'),
                ),
              ),
              const SizedBox(height: 8),
              CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
                      _body.value = MdActions.wrap(_body.value, '**'),
                  const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
                      _body.value = MdActions.wrap(_body.value, '*'),
                  const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
                      _body.value = MdActions.task(_body.value),
                },
                child: TextField(
                  enableIMEPersonalizedLearning: false,
                  controller: _body,
                  focusNode: _bodyFocus,
                  undoController: _undo,
                  inputFormatters: [MarkdownListFormatter()],
                  maxLines: null,
                  minLines: 12,
                  keyboardType: TextInputType.multiline,
                  textCapitalization: TextCapitalization.sentences,
                  style: theme.textTheme.bodyLarge,
                  decoration: bare('正文'),
                ),
              ),
              if (_attachments.isNotEmpty) ...[
                const SizedBox(height: 16),
                PhotoStrip(
                  attachments: _attachments,
                  onRemove: (a) {
                    setState(() => _attachments = [..._attachments]..remove(a));
                    _changed();
                  },
                ),
              ],
            ],
          ),
        ),
        FormatToolbar(controller: _body, undo: _undo, onPhoto: _addPhotos),
      ],
    );
  }
}
