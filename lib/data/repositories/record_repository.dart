import 'dart:async';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/security/password_strength.dart';
import '../db/database.dart';
import '../models/record_field.dart';
import '../models/record_view.dart';
import 'attachment_store.dart';

/// 记录排序方式。文件夹始终按名称排列（置顶的在前）。
enum SortMode {
  updated('最近修改'),
  created('创建时间'),
  name('名称');

  const SortMode(this.label);
  final String label;
}

/// 移动或重命名文件夹时的非法操作。
class FolderException implements Exception {
  const FolderException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 所有数据读写的唯一入口：保证文件夹层级、全文索引、附件文件与记录始终一致。
class RecordRepository {
  RecordRepository(this.db, this.attachments);

  final AppDatabase db;
  final AttachmentStore attachments;

  static const trashRetention = Duration(days: 30);
  static const _uuid = Uuid();

  DateTime _now() => DateTime.now().toUtc();

  // ───────────────────────── 记录查询 ─────────────────────────

  static const _viewColumns = '''
r.*,
(SELECT count(*) FROM attachments a WHERE a.record_id = r.id) AS x_att_count,
(SELECT a.uid FROM attachments a WHERE a.record_id = r.id ORDER BY a.position, a.id LIMIT 1) AS x_cover''';

  Selectable<RecordView> _views(String where, List<Variable> vars, {required String orderBy, int? limit}) {
    return db
        .customSelect(
          'SELECT $_viewColumns FROM records r WHERE $where ORDER BY $orderBy${limit == null ? '' : ' LIMIT $limit'}',
          variables: vars,
          readsFrom: {db.records, db.attachments},
        )
        .map((row) => RecordView(
              row: db.records.map(row.data),
              attachmentCount: row.read<int>('x_att_count'),
              coverUid: row.readNullable<String>('x_cover'),
            ));
  }

  static String _order(SortMode m) => switch (m) {
        SortMode.updated => 'r.pinned DESC, r.updated_at DESC',
        SortMode.created => 'r.pinned DESC, r.created_at DESC',
        SortMode.name => "r.pinned DESC, r.title = '', r.title COLLATE NOCASE, r.updated_at DESC",
      };

  /// 某个文件夹（为空表示根目录）中的记录。
  Stream<List<RecordView>> watchRecordsIn(int? folderId, {SortMode sort = SortMode.updated}) => _views(
        'r.deleted_at IS NULL AND r.folder_id IS ?',
        [Variable<int>(folderId)],
        orderBy: _order(sort),
      ).watch();

  Stream<RecordView?> watchRecord(int id) =>
      _views('r.id = ?', [Variable.withInt(id)], orderBy: 'r.id').watchSingleOrNull();

  Future<RecordView?> getRecord(int id) =>
      _views('r.id = ?', [Variable.withInt(id)], orderBy: 'r.id').getSingleOrNull();

  Future<List<RecordView>> allRecords() => _views('r.deleted_at IS NULL', const [], orderBy: 'r.id').get();

  Stream<List<AttachmentRow>> watchAttachments(int recordId) => (db.select(db.attachments)
        ..where((a) => a.recordId.equals(recordId))
        ..orderBy([(a) => OrderingTerm.asc(a.position), (a) => OrderingTerm.asc(a.id)]))
      .watch();

  Future<List<AttachmentRow>> getAttachments(int recordId) => (db.select(db.attachments)
        ..where((a) => a.recordId.equals(recordId))
        ..orderBy([(a) => OrderingTerm.asc(a.position), (a) => OrderingTerm.asc(a.id)]))
      .get();

  /// 全文搜索：按空白切分关键词，每个词都需命中标题、正文或非敏感字段。
  /// 3 个字符以上走 FTS5 trigram 索引，更短的词退回 LIKE。
  Future<List<RecordView>> search(String query, {int limit = 200}) {
    final terms = _terms(query);
    if (terms.isEmpty) return Future.value(const []);
    final where = <String>['r.deleted_at IS NULL'];
    final vars = <Variable>[];
    for (final term in terms) {
      if (term.runes.length >= 3) {
        where.add('r.id IN (SELECT rowid FROM record_search WHERE record_search MATCH ?)');
        vars.add(Variable.withString('"${term.replaceAll('"', '""')}"'));
      } else {
        final like = _like(term);
        where.add(
            "r.id IN (SELECT rowid FROM record_search WHERE title LIKE ? ESCAPE '\\' OR content LIKE ? ESCAPE '\\')");
        vars.addAll([Variable.withString(like), Variable.withString(like)]);
      }
    }
    return _views(where.join(' AND '), vars, orderBy: 'r.pinned DESC, r.updated_at DESC', limit: limit).get();
  }

  /// 名称包含全部关键词的文件夹。
  Future<List<FolderRow>> searchFolders(String query) {
    final terms = _terms(query);
    if (terms.isEmpty) return Future.value(const []);
    return (db.select(db.folders)
          ..where((f) {
            Expression<bool> e = f.deletedAt.isNull();
            for (final t in terms) {
              e = e & f.name.like(_like(t), escapeChar: r'\');
            }
            return e;
          })
          ..orderBy([(f) => OrderingTerm.asc(f.name)]))
        .get();
  }

  static List<String> _terms(String q) => q.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

  static String _like(String term) =>
      '%${term.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';

  // ───────────────────────── 文件夹 ─────────────────────────

  Stream<List<FolderView>> watchFoldersIn(int? parentId) => db
      .customSelect(
        '''SELECT f.*,
             (SELECT count(*) FROM folders c WHERE c.parent_id = f.id AND c.deleted_at IS NULL) AS x_folders,
             (SELECT count(*) FROM records r WHERE r.folder_id = f.id AND r.deleted_at IS NULL) AS x_records
           FROM folders f WHERE f.deleted_at IS NULL AND f.parent_id IS ?
           ORDER BY f.pinned DESC, f.name COLLATE NOCASE''',
        variables: [Variable<int>(parentId)],
        readsFrom: {db.folders, db.records},
      )
      .map((r) => FolderView(
            row: db.folders.map(r.data),
            folderCount: r.read<int>('x_folders'),
            recordCount: r.read<int>('x_records'),
          ))
      .watch();

  /// 所有未删除的文件夹（用于路径显示与移动目标选择）。
  Stream<List<FolderRow>> watchAllFolders() =>
      (db.select(db.folders)..where((f) => f.deletedAt.isNull())).watch();

  Future<List<FolderRow>> _folders({bool includeDeleted = false}) =>
      (db.select(db.folders)..where((f) => includeDeleted ? const Constant(true) : f.deletedAt.isNull())).get();

  /// [id] 自身及所有子孙文件夹。
  static Set<int> subtree(int id, Iterable<FolderRow> all) {
    final children = <int?, List<int>>{};
    for (final f in all) {
      children.putIfAbsent(f.parentId, () => []).add(f.id);
    }
    final out = <int>{};
    final stack = [id];
    while (stack.isNotEmpty) {
      final cur = stack.removeLast();
      if (out.add(cur)) stack.addAll(children[cur] ?? const []);
    }
    return out;
  }

  /// 同一目录下不允许重名：重名时自动加序号，如"工作 2"。
  Future<String> _uniqueName(String name, int? parentId, {int? exceptId}) async {
    final base = name.trim().isEmpty ? '新文件夹' : name.trim();
    final siblings = await (db.select(db.folders)
          ..where((f) =>
              f.deletedAt.isNull() &
              (parentId == null ? f.parentId.isNull() : f.parentId.equals(parentId)) &
              (exceptId == null ? const Constant(true) : f.id.equals(exceptId).not())))
        .map((f) => f.name)
        .get();
    if (!siblings.contains(base)) return base;
    var n = 2;
    while (siblings.contains('$base $n')) {
      n++;
    }
    return '$base $n';
  }

  Future<int> createFolder(String name, {int? parentId, String? uid}) async {
    final now = _now();
    return db.into(db.folders).insert(FoldersCompanion.insert(
          uid: uid ?? _uuid.v4(),
          parentId: Value(parentId),
          name: await _uniqueName(name, parentId),
          createdAt: now,
          updatedAt: now,
        ));
  }

  /// 按路径逐级查找或创建文件夹，返回最末一级的 id。用于导入。
  Future<int?> ensurePath(List<String> names, {int? parentId}) async {
    var current = parentId;
    for (final raw in names) {
      final name = raw.trim();
      if (name.isEmpty) continue;
      final existing = await (db.select(db.folders)
            ..where((f) =>
                f.deletedAt.isNull() &
                f.name.equals(name) &
                (current == null ? f.parentId.isNull() : f.parentId.equals(current))))
          .getSingleOrNull();
      current = existing?.id ?? await createFolder(name, parentId: current);
    }
    return current;
  }

  Future<void> renameFolder(int id, String name) async {
    final f = await (db.select(db.folders)..where((x) => x.id.equals(id))).getSingle();
    final unique = await _uniqueName(name, f.parentId, exceptId: id);
    await (db.update(db.folders)..where((x) => x.id.equals(id)))
        .write(FoldersCompanion(name: Value(unique), updatedAt: Value(_now())));
  }

  Future<void> setFolderPinned(int id, bool pinned) =>
      (db.update(db.folders)..where((f) => f.id.equals(id))).write(FoldersCompanion(pinned: Value(pinned)));

  Future<void> moveFolder(int id, int? newParentId) async {
    if (newParentId != null && subtree(id, await _folders()).contains(newParentId)) {
      throw const FolderException('不能把文件夹移动到它自己或它的子文件夹里');
    }
    final f = await (db.select(db.folders)..where((x) => x.id.equals(id))).getSingle();
    if (f.parentId == newParentId) return;
    final unique = await _uniqueName(f.name, newParentId, exceptId: id);
    await (db.update(db.folders)..where((x) => x.id.equals(id)))
        .write(FoldersCompanion(parentId: Value(newParentId), name: Value(unique), updatedAt: Value(_now())));
  }

  /// 文件夹（含子文件夹）中的记录数，删除前提示用。
  Future<int> countRecordsInSubtree(int folderId) async {
    final ids = subtree(folderId, await _folders());
    final n = await db
        .customSelect(
          'SELECT count(*) AS n FROM records WHERE deleted_at IS NULL AND folder_id IN (${ids.join(',')})',
        )
        .getSingle();
    return n.read<int>('n');
  }

  /// 把文件夹连同其中所有内容移入回收站（同一时间戳，可整体恢复）。
  Future<void> deleteFolder(int id) async {
    final stamp = _now();
    final ids = subtree(id, await _folders());
    await db.transaction(() async {
      await (db.update(db.folders)..where((f) => f.id.isIn(ids) & f.deletedAt.isNull()))
          .write(FoldersCompanion(deletedAt: Value(stamp)));
      await (db.update(db.records)..where((r) => r.folderId.isIn(ids) & r.deletedAt.isNull()))
          .write(RecordsCompanion(deletedAt: Value(stamp)));
    });
  }

  // ───────────────────────── 记录写入 ─────────────────────────

  /// 新建或更新记录，同时维护附件与搜索索引。返回记录 id。
  Future<int> save(RecordDraft d) async {
    final now = _now();
    final newAttachmentUids = <String>[];
    // 先把新附件加密写盘（事务外，避免长时间持有写锁）。
    final freshUids = <AttachmentDraft, String>{};
    for (final a in d.attachments) {
      if (a.bytes != null) {
        final uid = await attachments.save(a.bytes!);
        freshUids[a] = uid;
        newAttachmentUids.add(uid);
      }
    }

    final removedUids = <String>[];
    try {
      final id = await db.transaction(() async {
        int id;
        RecordFields fields;
        if (d.id == null) {
          fields = d.fields.mergedWith(null, now.toLocal());
          id = await db.into(db.records).insert(RecordsCompanion.insert(
                uid: d.uid ?? _uuid.v4(),
                folderId: Value(d.folderId),
                title: Value(d.title.trim()),
                body: Value(d.body),
                fields: Value(fields.encode()),
                pinned: Value(d.pinned),
                createdAt: now,
                updatedAt: now,
              ));
        } else {
          id = d.id!;
          final existing = await (db.select(db.records)..where((r) => r.id.equals(id))).getSingle();
          fields = d.fields.mergedWith(RecordFields.decode(existing.fields), now.toLocal());
          await (db.update(db.records)..where((r) => r.id.equals(id))).write(RecordsCompanion(
            folderId: Value(d.folderId),
            title: Value(d.title.trim()),
            body: Value(d.body),
            fields: Value(fields.encode()),
            pinned: Value(d.pinned),
            updatedAt: Value(now),
          ));
        }

        // 附件：保留列表中的，删除其余，按顺序写入位置。
        final before = await getAttachments(id);
        final keep = {for (final a in d.attachments) if (a.existing != null) a.existing!.id};
        for (final old in before.where((a) => !keep.contains(a.id))) {
          await (db.delete(db.attachments)..where((a) => a.id.equals(old.id))).go();
          removedUids.add(old.uid);
        }
        for (var i = 0; i < d.attachments.length; i++) {
          final a = d.attachments[i];
          if (a.existing != null) {
            await (db.update(db.attachments)..where((x) => x.id.equals(a.existing!.id)))
                .write(AttachmentsCompanion(position: Value(i)));
          } else {
            await db.into(db.attachments).insert(AttachmentsCompanion.insert(
                  uid: freshUids[a]!,
                  recordId: id,
                  mime: a.mime!,
                  size: a.bytes!.length,
                  width: Value(a.width),
                  height: Value(a.height),
                  position: Value(i),
                  createdAt: now,
                ));
          }
        }

        await _index(id, d.title, _searchContent(d.body, fields));
        return id;
      });
      for (final uid in removedUids) {
        await attachments.delete(uid);
      }
      return id;
    } catch (_) {
      // 事务失败：清理刚写入的附件文件，避免孤儿。
      for (final uid in newAttachmentUids) {
        await attachments.delete(uid);
      }
      rethrow;
    }
  }

  /// 进入全文索引的内容：正文 + 非敏感字段，绝不包含密码等敏感值。
  static String _searchContent(String body, RecordFields fields) => '${fields.searchableText}\n$body';

  Future<void> _index(int id, String title, String content) async {
    await db.customStatement('DELETE FROM record_search WHERE rowid = ?', [id]);
    await db.customStatement('INSERT INTO record_search(rowid, title, content) VALUES (?, ?, ?)', [id, title, content]);
  }

  /// 重建全文索引（导入备份后使用）。
  Future<void> rebuildSearchIndex() async {
    await db.transaction(() async {
      await db.customStatement('DELETE FROM record_search');
      for (final r in await db.select(db.records).get()) {
        await _index(r.id, r.title, _searchContent(r.body, RecordFields.decode(r.fields)));
      }
    });
  }

  /// 只更新正文（例如在阅读时勾选待办），不触碰其他字段。
  Future<void> updateBody(int id, String body) async {
    final r = await (db.select(db.records)..where((x) => x.id.equals(id))).getSingle();
    await db.transaction(() async {
      await (db.update(db.records)..where((x) => x.id.equals(id)))
          .write(RecordsCompanion(body: Value(body), updatedAt: Value(_now())));
      await _index(id, r.title, _searchContent(body, RecordFields.decode(r.fields)));
    });
  }

  Future<void> moveRecord(int id, int? folderId) =>
      (db.update(db.records)..where((r) => r.id.equals(id))).write(RecordsCompanion(folderId: Value(folderId)));

  Future<void> setPinned(int id, bool pinned) =>
      (db.update(db.records)..where((r) => r.id.equals(id))).write(RecordsCompanion(pinned: Value(pinned)));

  Future<void> moveToTrash(int id) =>
      (db.update(db.records)..where((r) => r.id.equals(id))).write(RecordsCompanion(deletedAt: Value(_now())));

  // ───────────────────────── 回收站 ─────────────────────────

  /// 回收站中的顶层项目：被删除的文件夹（其父文件夹未删除）与单独删除的记录。
  Stream<List<TrashItem>> watchTrash() => db
      .customSelect('SELECT 1', readsFrom: {db.folders, db.records})
      .watch()
      .asyncMap((_) => _loadTrash());

  Future<List<TrashItem>> _loadTrash() async {
    final folders = await _folders(includeDeleted: true);
    final byId = {for (final f in folders) f.id: f};
    final deleted = await _views('r.deleted_at IS NOT NULL', const [], orderBy: 'r.deleted_at DESC').get();
    bool liveParent(int? id) => id == null || byId[id]?.deletedAt == null;

    final items = <TrashItem>[];
    for (final f in folders.where((f) => f.deletedAt != null && liveParent(f.parentId))) {
      final ids = subtree(f.id, folders);
      final n = deleted.where((r) => ids.contains(r.folderId) && r.row.deletedAt == f.deletedAt).length;
      items.add(TrashItem.folder(f, recordCount: n));
    }
    for (final r in deleted.where((r) => liveParent(r.folderId))) {
      items.add(TrashItem.record(r));
    }
    items.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return items;
  }

  Future<void> restoreRecord(int id) async {
    final r = await (db.select(db.records)..where((x) => x.id.equals(id))).getSingle();
    int? folderId = r.folderId;
    if (folderId != null) {
      final f = await (db.select(db.folders)..where((x) => x.id.equals(folderId!))).getSingleOrNull();
      if (f == null || f.deletedAt != null) folderId = null; // 原文件夹已不在，恢复到根目录
    }
    await (db.update(db.records)..where((x) => x.id.equals(id)))
        .write(RecordsCompanion(deletedAt: const Value(null), folderId: Value(folderId)));
  }

  /// 恢复文件夹及同一次被删除的全部内容。
  Future<void> restoreFolder(int id) async {
    final all = await _folders(includeDeleted: true);
    final f = all.firstWhere((x) => x.id == id);
    final stamp = f.deletedAt;
    if (stamp == null) return;
    final ids = subtree(id, all).where((i) => all.firstWhere((x) => x.id == i).deletedAt == stamp).toSet();
    final name = await _uniqueName(f.name, f.parentId);
    await db.transaction(() async {
      await (db.update(db.folders)..where((x) => x.id.isIn(ids))).write(const FoldersCompanion(deletedAt: Value(null)));
      await (db.update(db.folders)..where((x) => x.id.equals(id))).write(FoldersCompanion(name: Value(name)));
      await (db.update(db.records)..where((r) => r.folderId.isIn(ids) & r.deletedAt.equals(stamp)))
          .write(const RecordsCompanion(deletedAt: Value(null)));
    });
  }

  /// 永久删除记录（含附件文件与索引）。
  Future<void> purgeRecord(int id) async {
    final atts = await getAttachments(id);
    await db.transaction(() async {
      await db.customStatement('DELETE FROM record_search WHERE rowid = ?', [id]);
      await (db.delete(db.records)..where((r) => r.id.equals(id))).go();
    });
    for (final a in atts) {
      await attachments.delete(a.uid);
    }
  }

  /// 永久删除文件夹及其中的一切。
  Future<void> purgeFolder(int id) async {
    final ids = subtree(id, await _folders(includeDeleted: true));
    final recordIds = await (db.selectOnly(db.records)
          ..addColumns([db.records.id])
          ..where(db.records.folderId.isIn(ids)))
        .map((r) => r.read(db.records.id)!)
        .get();
    for (final rid in recordIds) {
      await purgeRecord(rid);
    }
    await (db.delete(db.folders)..where((f) => f.id.isIn(ids))).go();
  }

  Future<int> emptyTrash() async {
    final items = await _loadTrash();
    for (final i in items) {
      if (i.folder != null) {
        await purgeFolder(i.folder!.id);
      } else {
        await purgeRecord(i.record!.id);
      }
    }
    return items.length;
  }

  /// 自动清理超过保留期的回收站项目。
  Future<int> purgeExpiredTrash() async {
    final cutoff = _now().subtract(trashRetention);
    final items = (await _loadTrash()).where((i) => i.deletedAt.isBefore(cutoff)).toList();
    for (final i in items) {
      if (i.folder != null) {
        await purgeFolder(i.folder!.id);
      } else {
        await purgeRecord(i.record!.id);
      }
    }
    return items.length;
  }

  // ───────────────────────── 统计 / 密码检查 ─────────────────────────

  Stream<VaultStats> watchStats() => db
      .customSelect(
        '''SELECT
             (SELECT count(*) FROM records WHERE deleted_at IS NULL) AS records,
             (SELECT count(*) FROM folders WHERE deleted_at IS NULL) AS folders,
             (SELECT count(*) FROM attachments) AS atts''',
        readsFrom: {db.records, db.folders, db.attachments},
      )
      .watchSingle()
      .map((r) => VaultStats(
            records: r.read<int>('records'),
            folders: r.read<int>('folders'),
            attachments: r.read<int>('atts'),
          ));

  /// 检查所有"密码"类型的字段：弱密码、重复使用、一年以上未更换。
  Stream<AuditReport> watchAudit() => _views(
        "r.deleted_at IS NULL AND r.fields IS NOT NULL AND r.fields LIKE '%\"t\":\"password\"%'",
        const [],
        orderBy: 'r.title COLLATE NOCASE',
      ).watch().map((records) {
        final weak = <PasswordRef>[];
        final old = <PasswordRef>[];
        final byPassword = <String, List<PasswordRef>>{};
        final now = DateTime.now();
        var total = 0;
        for (final r in records) {
          for (final f in r.fields.ofType(FieldType.password)) {
            total++;
            final ref = PasswordRef(r, f);
            if (PasswordStrength.evaluate(f.value).score <= 1) weak.add(ref);
            byPassword.putIfAbsent(f.value, () => []).add(ref);
            final changed = f.changedAt ?? r.row.createdAt.toLocal();
            if (now.difference(changed).inDays > 365) old.add(ref);
          }
        }
        return AuditReport(
          weak: weak,
          reused: byPassword.values.where((g) => g.length > 1).toList(),
          old: old,
          total: total,
        );
      });

  // ───────────────────────── 元数据 / 维护 ─────────────────────────

  Future<String?> getMeta(String key) async =>
      (await (db.select(db.meta)..where((m) => m.key.equals(key))).getSingleOrNull())?.value;

  Stream<String?> watchMeta(String key) =>
      (db.select(db.meta)..where((m) => m.key.equals(key))).watchSingleOrNull().map((r) => r?.value);

  Future<void> setMeta(String key, String value) =>
      db.into(db.meta).insertOnConflictUpdate(MetaCompanion.insert(key: key, value: value));

  /// 启动维护：清理过期回收站与孤立附件。
  Future<void> maintenance() async {
    await purgeExpiredTrash();
    final uids = await (db.selectOnly(db.attachments)..addColumns([db.attachments.uid]))
        .map((r) => r.read(db.attachments.uid)!)
        .get();
    await attachments.removeOrphans(uids.toSet());
  }
}
