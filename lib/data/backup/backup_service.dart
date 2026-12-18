import 'dart:io';

import 'package:drift/drift.dart';

import '../../core/crypto/kdf.dart';
import '../db/database.dart';
import '../repositories/record_repository.dart';
import 'backup_codec.dart';

enum ImportMode {
  /// 合并：新增本机没有的内容；同一条记录以较新的修改时间为准。
  merge,

  /// 替换：先清空本机全部数据，再完整恢复。
  replace,
}

class BackupManifest {
  BackupManifest(this.json);
  final Map<String, dynamic> json;

  DateTime? get createdAt => DateTime.tryParse(json['createdAt'] as String? ?? '')?.toLocal();
  int get records => (json['counts']?['records'] as int?) ?? 0;
  int get folders => (json['counts']?['folders'] as int?) ?? 0;
  int get attachments => (json['counts']?['attachments'] as int?) ?? 0;
}

class ImportResult {
  int added = 0;
  int updated = 0;
  int skipped = 0;
  int attachments = 0;
}

typedef ProgressCallback = void Function(double progress, String stage);

/// 加密备份的导出与恢复。
class BackupService {
  BackupService(this.repo, {this.kdfParams = KdfParams.standard, this.appVersion = '1.0.0'});

  final RecordRepository repo;
  final KdfParams kdfParams;
  final String appVersion;

  AppDatabase get _db => repo.db;

  static const lastBackupKey = 'last_backup_at';

  static String _t(DateTime d) => d.toUtc().toIso8601String();

  Future<BackupManifest> export(File out, String password, {ProgressCallback? onProgress}) async {
    onProgress?.call(0, '正在派生密钥');
    final folders = await _db.select(_db.folders).get();
    final records = await _db.select(_db.records).get();
    final atts = await (_db.select(_db.attachments)..orderBy([(a) => OrderingTerm.asc(a.id)])).get();
    final folderUid = {for (final f in folders) f.id: f.uid};
    final attsByRecord = <int, List<AttachmentRow>>{};
    for (final a in atts) {
      attsByRecord.putIfAbsent(a.recordId, () => []).add(a);
    }

    final manifest = {
      'type': 'manifest',
      'createdAt': _t(DateTime.now()),
      'app': appVersion,
      'counts': {'records': records.length, 'folders': folders.length, 'attachments': atts.length},
    };

    final writer = await BackupWriter.create(out, password, params: kdfParams);
    try {
      await writer.addJson(manifest);
      await writer.addJson({
        'type': 'folders',
        'items': [
          for (final f in folders)
            {
              'uid': f.uid,
              'parent': f.parentId == null ? null : folderUid[f.parentId],
              'name': f.name,
              'pinned': f.pinned,
              'createdAt': _t(f.createdAt),
              'updatedAt': _t(f.updatedAt),
              'deletedAt': f.deletedAt == null ? null : _t(f.deletedAt!),
            },
        ],
      });

      final total = records.length + atts.length;
      var done = 0;
      for (var i = 0; i < records.length; i += 100) {
        final batch = records.skip(i).take(100);
        await writer.addJson({
          'type': 'records',
          'items': [
            for (final r in batch)
              {
                'uid': r.uid,
                'folder': r.folderId == null ? null : folderUid[r.folderId],
                'title': r.title,
                'body': r.body,
                'fields': r.fields,
                'pinned': r.pinned,
                'createdAt': _t(r.createdAt),
                'updatedAt': _t(r.updatedAt),
                'deletedAt': r.deletedAt == null ? null : _t(r.deletedAt!),
                'attachments': [
                  for (final a in attsByRecord[r.id] ?? const <AttachmentRow>[])
                    {
                      'uid': a.uid,
                      'mime': a.mime,
                      'width': a.width,
                      'height': a.height,
                      'position': a.position,
                      'createdAt': _t(a.createdAt),
                    },
                ],
              },
          ],
        });
        done += batch.length;
        onProgress?.call(total == 0 ? 1 : done / total, '正在写入记录');
      }
      for (final a in atts) {
        try {
          await writer.addAttachment(a.uid, await repo.attachments.read(a.uid));
        } on FileSystemException {
          // 附件文件丢失：跳过，不让整次备份失败。
        }
        done++;
        onProgress?.call(done / total, '正在写入照片');
      }
      await writer.finish();
    } catch (_) {
      await writer.abort();
      if (await out.exists()) await out.delete();
      rethrow;
    }
    await repo.setMeta(lastBackupKey, _t(DateTime.now()));
    onProgress?.call(1, '完成');
    return BackupManifest(manifest);
  }

  /// 仅验证密码并读取清单（用于导入前预览）。
  Future<BackupManifest> inspect(File file, String password) async {
    final reader = await BackupReader.open(file, password);
    final m = BackupManifest(reader.manifest);
    await reader.close();
    return m;
  }

  Future<ImportResult> import(
    File file,
    String password, {
    ImportMode mode = ImportMode.merge,
    ProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, '正在验证备份密码');
    final reader = await BackupReader.open(file, password);
    final manifest = BackupManifest(reader.manifest);
    final total = (manifest.records + manifest.attachments).clamp(1, 1 << 31);
    var done = 0;
    final result = ImportResult();

    if (mode == ImportMode.replace) {
      onProgress?.call(0, '正在清空本机数据');
      await _wipeAll();
    }

    final folderIds = <String, int>{}; // 备份中的 uid → 本机 id
    final pendingAtts = <String, (String, Map<String, dynamic>)>{}; // 附件 uid → (记录 uid, 元数据)

    await for (final chunk in reader.chunks()) {
      switch (chunk) {
        case JsonChunk(:final json) when json['type'] == 'folders':
          await _db.transaction(() => _importFolders((json['items'] as List).cast<Map<String, dynamic>>(), folderIds));
        case JsonChunk(:final json) when json['type'] == 'records':
          final items = (json['items'] as List).cast<Map<String, dynamic>>();
          await _db.transaction(() async {
            for (final item in items) {
              await _importRecord(item, folderIds, result, pendingAtts);
            }
          });
          done += items.length;
          onProgress?.call(done / total, '正在恢复记录');
        case AttachmentChunk(:final uid, :final bytes):
          final pending = pendingAtts.remove(uid);
          if (pending != null) {
            await _importAttachment(uid, bytes, pending.$1, pending.$2);
            result.attachments++;
          }
          done++;
          onProgress?.call(done / total, '正在恢复照片');
        case JsonChunk():
          break; // 未来版本的扩展块：忽略
      }
    }

    onProgress?.call(1, '正在重建搜索索引');
    await repo.rebuildSearchIndex();
    await repo.maintenance();
    onProgress?.call(1, '完成');
    return result;
  }

  static DateTime? _time(Object? v) => v == null ? null : DateTime.parse(v as String).toUtc();

  /// 两遍处理：先确保每个文件夹都存在，再按备份中的父子关系连接。
  Future<void> _importFolders(List<Map<String, dynamic>> items, Map<String, int> ids) async {
    final newer = <String>{};
    for (final f in items) {
      final uid = f['uid'] as String;
      final local = await (_db.select(_db.folders)..where((x) => x.uid.equals(uid))).getSingleOrNull();
      final updatedAt = _time(f['updatedAt'])!;
      if (local == null) {
        ids[uid] = await _db.into(_db.folders).insert(FoldersCompanion.insert(
              uid: uid,
              name: f['name'] as String? ?? '文件夹',
              pinned: Value(f['pinned'] as bool? ?? false),
              createdAt: _time(f['createdAt'])!,
              updatedAt: updatedAt,
              deletedAt: Value(_time(f['deletedAt'])),
            ));
        newer.add(uid);
      } else {
        ids[uid] = local.id;
        if (updatedAt.isAfter(local.updatedAt.toUtc())) {
          await (_db.update(_db.folders)..where((x) => x.id.equals(local.id))).write(FoldersCompanion(
            name: Value(f['name'] as String? ?? local.name),
            pinned: Value(f['pinned'] as bool? ?? local.pinned),
            updatedAt: Value(updatedAt),
            deletedAt: Value(_time(f['deletedAt'])),
          ));
          newer.add(uid);
        }
      }
    }
    for (final f in items) {
      final uid = f['uid'] as String;
      if (!newer.contains(uid)) continue;
      final parent = f['parent'] as String?;
      await (_db.update(_db.folders)..where((x) => x.id.equals(ids[uid]!)))
          .write(FoldersCompanion(parentId: Value(parent == null ? null : ids[parent])));
    }
  }

  Future<void> _importRecord(
    Map<String, dynamic> j,
    Map<String, int> folderIds,
    ImportResult result,
    Map<String, (String, Map<String, dynamic>)> pendingAtts,
  ) async {
    final uid = j['uid'] as String?;
    if (uid == null) {
      result.skipped++;
      return;
    }
    final updatedAt = _time(j['updatedAt'])!;
    final folder = j['folder'] as String?;
    final companion = RecordsCompanion(
      uid: Value(uid),
      folderId: Value(folder == null ? null : folderIds[folder]),
      title: Value(j['title'] as String? ?? ''),
      body: Value(j['body'] as String? ?? ''),
      fields: Value(j['fields'] as String?),
      pinned: Value(j['pinned'] as bool? ?? false),
      createdAt: Value(_time(j['createdAt'])!),
      updatedAt: Value(updatedAt),
      deletedAt: Value(_time(j['deletedAt'])),
    );

    final local = await (_db.select(_db.records)..where((r) => r.uid.equals(uid))).getSingleOrNull();
    int id;
    if (local == null) {
      id = await _db.into(_db.records).insert(companion);
      result.added++;
    } else if (updatedAt.isAfter(local.updatedAt.toUtc())) {
      id = local.id;
      await (_db.update(_db.records)..where((r) => r.id.equals(id))).write(companion);
      // 以备份为准替换附件。
      final incoming = {for (final a in (j['attachments'] as List? ?? const [])) (a as Map)['uid'] as String};
      for (final a in (await repo.getAttachments(id)).where((a) => !incoming.contains(a.uid))) {
        await (_db.delete(_db.attachments)..where((x) => x.id.equals(a.id))).go();
        await repo.attachments.delete(a.uid);
      }
      result.updated++;
    } else {
      result.skipped++;
      return;
    }

    for (final a in (j['attachments'] as List? ?? const []).cast<Map<String, dynamic>>()) {
      final aUid = a['uid'] as String;
      final exists = await (_db.select(_db.attachments)..where((x) => x.uid.equals(aUid))).getSingleOrNull();
      if (exists == null) pendingAtts[aUid] = (uid, a);
    }
  }

  Future<void> _importAttachment(String uid, Uint8List bytes, String recordUid, Map<String, dynamic> meta) async {
    final record = await (_db.select(_db.records)..where((r) => r.uid.equals(recordUid))).getSingleOrNull();
    if (record == null) return;
    await repo.attachments.save(bytes, uid: uid);
    await _db.into(_db.attachments).insert(
          AttachmentsCompanion.insert(
            uid: uid,
            recordId: record.id,
            mime: meta['mime'] as String? ?? 'image/jpeg',
            size: bytes.length,
            width: Value(meta['width'] as int?),
            height: Value(meta['height'] as int?),
            position: Value(meta['position'] as int? ?? 0),
            createdAt: _time(meta['createdAt']) ?? DateTime.now().toUtc(),
          ),
          mode: InsertMode.insertOrIgnore,
        );
  }

  Future<void> _wipeAll() async {
    final atts = await _db.select(_db.attachments).get();
    await _db.transaction(() async {
      await _db.delete(_db.attachments).go();
      await _db.delete(_db.records).go();
      await _db.delete(_db.folders).go();
      await _db.customStatement('DELETE FROM record_search');
    });
    for (final a in atts) {
      await repo.attachments.delete(a.uid);
    }
  }
}
