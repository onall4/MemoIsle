import 'dart:typed_data';

import '../../core/util/markdown.dart';
import '../db/database.dart';
import 'record_field.dart';

/// 列表与记录页使用的视图：记录本身 + 附件摘要。
class RecordView {
  RecordView({required this.row, required this.attachmentCount, this.coverUid});

  final RecordRow row;
  final int attachmentCount;

  /// 第一张图片的 uid，用作列表缩略图。
  final String? coverUid;

  int get id => row.id;
  int? get folderId => row.folderId;
  String get title => row.title;
  String get body => row.body;
  bool get pinned => row.pinned;

  RecordFields? _fields;
  RecordFields get fields => _fields ??= RecordFields.decode(row.fields);

  List<String>? _lines;
  List<String> get _plain => _lines ??= Md.plainLines(row.body);

  /// 没有标题时，用正文第一行或第一个字段的值。
  String get displayTitle {
    if (row.title.trim().isNotEmpty) return row.title.trim();
    if (_plain.isNotEmpty) return _clip(_plain.first, 40);
    final s = fields.summary;
    return s.isNotEmpty ? s : '无标题';
  }

  /// 列表第二行：字段摘要或正文开头（不重复标题行）。
  String get preview {
    final s = fields.summary;
    final lines = row.title.trim().isEmpty ? _plain.skip(1) : _plain;
    final text = lines.join(' ');
    if (s.isNotEmpty && s != displayTitle) return text.isEmpty ? s : '$s  ·  $text';
    return text;
  }

  static String _clip(String s, int n) => s.length > n ? '${s.substring(0, n)}…' : s;
}

/// 新建或修改记录时的输入。
class RecordDraft {
  const RecordDraft({
    this.id,
    this.uid,
    this.folderId,
    this.title = '',
    this.body = '',
    this.fields = RecordFields.empty,
    this.pinned = false,
    this.attachments = const [],
  });

  final int? id;
  final String? uid;
  final int? folderId;
  final String title;
  final String body;
  final RecordFields fields;
  final bool pinned;

  /// 最终的附件列表（按显示顺序）：已有附件保留 uid，新附件带字节。
  final List<AttachmentDraft> attachments;

  bool get isEmpty =>
      title.trim().isEmpty &&
      body.trim().isEmpty &&
      fields.fields.every((f) => f.value.trim().isEmpty) &&
      attachments.isEmpty;
}

class AttachmentDraft {
  const AttachmentDraft.existing(AttachmentRow this.existing)
      : bytes = null,
        mime = null,
        width = null,
        height = null;

  const AttachmentDraft.fresh({
    required Uint8List this.bytes,
    required String this.mime,
    this.width,
    this.height,
  }) : existing = null;

  final AttachmentRow? existing;
  final Uint8List? bytes;
  final String? mime;
  final int? width;
  final int? height;
}

/// 文件夹 id 的完整路径（从根开始的各级名称）。根目录为空列表。
List<FolderRow> folderChain(int? folderId, Map<int, FolderRow> folders) {
  final out = <FolderRow>[];
  var cur = folderId;
  final seen = <int>{};
  while (cur != null && folders[cur] != null && seen.add(cur)) {
    out.insert(0, folders[cur]!);
    cur = folders[cur]!.parentId;
  }
  return out;
}

/// "工作 / 账号" 形式的路径文字。
String folderPath(int? folderId, Map<int, FolderRow> folders) =>
    folderChain(folderId, folders).map((f) => f.name).join(' / ');

/// 文件夹及其直接包含的内容数量。
class FolderView {
  const FolderView({required this.row, required this.folderCount, required this.recordCount});
  final FolderRow row;
  final int folderCount;
  final int recordCount;

  int get id => row.id;
  String get name => row.name;
  int get itemCount => folderCount + recordCount;
}

/// 回收站中的一项：被删除的文件夹（连同其内容）或单独删除的记录。
class TrashItem {
  const TrashItem.folder(FolderRow this.folder, {required this.recordCount})
      : record = null;
  const TrashItem.record(RecordView this.record)
      : folder = null,
        recordCount = 0;

  final FolderRow? folder;
  final RecordView? record;

  /// 文件夹中一并删除的记录数。
  final int recordCount;

  DateTime get deletedAt => (folder?.deletedAt ?? record!.row.deletedAt)!;
  String get name => folder?.name ?? record!.displayTitle;
}

class VaultStats {
  const VaultStats({required this.records, required this.folders, required this.attachments});
  final int records;
  final int folders;
  final int attachments;

  static const empty = VaultStats(records: 0, folders: 0, attachments: 0);
}

/// 指向某条记录中的某个密码字段。
class PasswordRef {
  const PasswordRef(this.record, this.field);
  final RecordView record;
  final RecordField field;
}

/// 密码检查结果。
class AuditReport {
  const AuditReport({required this.weak, required this.reused, required this.old, required this.total});

  final List<PasswordRef> weak;

  /// 使用相同密码的分组。
  final List<List<PasswordRef>> reused;
  final List<PasswordRef> old;

  int get reusedCount => reused.fold(0, (n, g) => n + g.length);

  /// 密码字段总数。
  final int total;

  /// 有问题的记录数（同一记录多种问题只算一次）。
  int get issueCount => {
        ...weak.map((e) => e.record.id),
        for (final g in reused) ...g.map((e) => e.record.id),
        ...old.map((e) => e.record.id),
      }.length;
}
