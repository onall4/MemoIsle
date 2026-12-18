import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/core/crypto/bytes.dart';
import 'package:memoisle/data/db/connection.dart';
import 'package:memoisle/data/db/database.dart';
import 'package:memoisle/data/models/record_field.dart';
import 'package:memoisle/data/models/record_view.dart';
import 'package:memoisle/data/repositories/attachment_store.dart';
import 'package:memoisle/data/repositories/record_repository.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory dir;
  late AppDatabase db;
  late RecordRepository repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('memoisle_repo');
    db = openEncryptedDatabase(File('${dir.path}/test.db'), Bytes.toHex(Bytes.random(32)));
    repo = RecordRepository(db, AttachmentStore(Directory('${dir.path}/att'), Bytes.random(32)));
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  RecordDraft note(String body, {int? folderId, String title = ''}) =>
      RecordDraft(folderId: folderId, title: title, body: body);

  RecordDraft account(String title, String password, {int? folderId}) => RecordDraft(
        folderId: folderId,
        title: title,
        fields: RecordFields(fields: [
          const RecordField(type: FieldType.text, label: '用户名', value: 'me'),
          RecordField(type: FieldType.password, label: '密码', value: password),
        ]),
      );

  group('加密数据库文件', () {
    test('落盘文件不含明文，且错误密钥无法打开', () async {
      final file = File('${dir.path}/enc.db');
      final key = Bytes.toHex(Bytes.random(32));
      final d1 = openEncryptedDatabase(file, key);
      final r1 = RecordRepository(d1, AttachmentStore(Directory('${dir.path}/a1'), Bytes.random(32)));
      await r1.save(note('海边的秘密基地 SECRET_MARKER_42'));
      await d1.close();

      final raw = await file.readAsBytes();
      expect(ascii.decode(raw.sublist(0, 15), allowInvalid: true), isNot('SQLite format 3'));
      expect(latin1.decode(raw).contains('SECRET_MARKER_42'), isFalse);

      final wrong = openEncryptedDatabase(file, Bytes.toHex(Bytes.random(32)));
      await expectLater(wrong.customSelect('SELECT 1').get(), throwsA(anything));
      await wrong.close();

      final d2 = openEncryptedDatabase(file, key);
      final r2 = RecordRepository(d2, AttachmentStore(Directory('${dir.path}/a1'), Bytes.random(32)));
      expect((await r2.watchRecordsIn(null).first).single.body, contains('SECRET_MARKER_42'));
      await d2.close();
    });
  });

  group('文件夹层级', () {
    test('创建、嵌套、计数与同名自动编号', () async {
      final work = await repo.createFolder('工作');
      final accounts = await repo.createFolder('账号', parentId: work);
      await repo.createFolder('工作');
      await repo.save(note('会议纪要', folderId: work));
      await repo.save(account('GitLab', 'Xk9#mP2vQ7rT', folderId: accounts));

      final root = await repo.watchFoldersIn(null).first;
      expect(root.map((f) => f.name), ['工作', '工作 2']);
      expect(root.first.folderCount, 1);
      expect(root.first.recordCount, 1);
      expect((await repo.watchFoldersIn(work).first).single.name, '账号');
      expect((await repo.watchRecordsIn(accounts).first).single.title, 'GitLab');
      expect(await repo.watchRecordsIn(null).first, isEmpty);
    });

    test('重命名时同目录重名自动编号', () async {
      await repo.createFolder('照片');
      final b = await repo.createFolder('临时');
      await repo.renameFolder(b, '照片');
      expect((await repo.watchFoldersIn(null).first).map((f) => f.name).toSet(), {'照片', '照片 2'});
    });

    test('移动文件夹：不能移入自己或子孙', () async {
      final a = await repo.createFolder('A');
      final b = await repo.createFolder('B', parentId: a);
      final c = await repo.createFolder('C', parentId: b);
      await expectLater(repo.moveFolder(a, c), throwsA(isA<FolderException>()));
      await expectLater(repo.moveFolder(a, a), throwsA(isA<FolderException>()));

      await repo.createFolder('C');
      await repo.moveFolder(c, null);
      expect((await repo.watchFoldersIn(null).first).map((f) => f.name).toSet(), {'A', 'C', 'C 2'});
      expect(await repo.watchFoldersIn(b).first, isEmpty);
    });

    test('ensurePath 逐级查找或创建', () async {
      final id = await repo.ensurePath(['家', '证件', '护照']);
      expect(await repo.ensurePath(['家', '证件', '护照']), id);
      expect((await repo.watchFoldersIn(null).first).single.name, '家');
    });

    test('删除文件夹进入回收站，可整体恢复', () async {
      final a = await repo.createFolder('A');
      final b = await repo.createFolder('B', parentId: a);
      await repo.save(note('a1', folderId: a));
      await repo.save(note('b1', folderId: b));
      // 先单独删除一条，再删除整个文件夹
      final early = await repo.save(note('b2', folderId: b));
      await repo.moveToTrash(early);
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(await repo.countRecordsInSubtree(a), 2);
      await repo.deleteFolder(a);
      expect(await repo.watchFoldersIn(null).first, isEmpty);
      expect(await repo.search('b1'), isEmpty);

      final trash = await repo.watchTrash().first;
      expect(trash.single.folder!.name, 'A'); // 只显示顶层的文件夹 A
      expect(trash.single.recordCount, 2);

      await repo.restoreFolder(a);
      expect((await repo.watchFoldersIn(null).first).single.recordCount, 1);
      expect((await repo.watchRecordsIn(b).first).single.body, 'b1');
      // 先前单独删除的那条仍在回收站
      expect((await repo.watchTrash().first).single.record!.body, 'b2');
    });

    test('清空回收站会清理文件夹中的记录与附件', () async {
      final a = await repo.createFolder('A');
      final id = await repo.save(RecordDraft(
        folderId: a,
        body: '有图',
        attachments: [AttachmentDraft.fresh(bytes: Uint8List.fromList([1, 2, 3]), mime: 'image/png')],
      ));
      final uid = (await repo.getAttachments(id)).single.uid;
      await repo.deleteFolder(a);
      expect(await repo.emptyTrash(), 1);
      expect(await repo.getRecord(id), isNull);
      expect(await repo.attachments.exists(uid), isFalse);
      expect(await repo.watchTrash().first, isEmpty);
    });
  });

  group('记录', () {
    test('移动、置顶、排序', () async {
      final f = await repo.createFolder('F');
      final id1 = await repo.save(note('第一条', title: 'b'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final id2 = await repo.save(note('第二条', title: 'a'));
      expect((await repo.watchRecordsIn(null).first).map((r) => r.id), [id2, id1]);
      expect((await repo.watchRecordsIn(null, sort: SortMode.name).first).map((r) => r.id), [id2, id1]);
      expect((await repo.watchRecordsIn(null, sort: SortMode.created).first).map((r) => r.id), [id2, id1]);
      await repo.setPinned(id1, true);
      expect((await repo.watchRecordsIn(null).first).first.id, id1);
      await repo.moveRecord(id1, f);
      expect((await repo.watchRecordsIn(f).first).single.id, id1);
    });

    test('勾选待办只更新正文并同步索引', () async {
      final id = await repo.save(note('- [ ] 买牛奶\n- [ ] 交电费'));
      await repo.updateBody(id, '- [x] 买牛奶\n- [ ] 交电费');
      expect((await repo.getRecord(id))!.body, startsWith('- [x]'));
      expect((await repo.search('交电费')).single.id, id);
    });

    test('标题与预览来自正文（去掉 Markdown 标记）', () async {
      final id = await repo.save(note('# 装修清单\n- [ ] **买**瓷砖\n> 记得比价'));
      final r = (await repo.getRecord(id))!;
      expect(r.displayTitle, '装修清单');
      expect(r.preview, '买瓷砖 记得比价');
    });

    test('密码字段修改时保留历史与修改时间', () async {
      final id = await repo.save(account('Mail', 'first-password'));
      var f = (await repo.getRecord(id))!.fields;
      expect(f.fields[1].changedAt, isNotNull);
      expect(f.history, isEmpty);

      await repo.save(RecordDraft(
        id: id,
        title: 'Mail',
        fields: RecordFields(fields: [f.fields[0], f.fields[1].copyWith(value: 'second-password')], history: f.history),
      ));
      f = (await repo.getRecord(id))!.fields;
      expect(f.primaryPassword, 'second-password');
      expect(f.history.single.value, 'first-password');

      // 不改密码时历史不变
      await repo.save(RecordDraft(id: id, title: 'Mail 2', fields: f));
      expect((await repo.getRecord(id))!.fields.history.length, 1);
    });

    test('密码检查：弱密码与重复使用', () async {
      await repo.save(account('A', '123456'));
      await repo.save(account('B', 'Same-Strong-Pass-2024!x'));
      await repo.save(account('C', 'Same-Strong-Pass-2024!x'));
      await repo.save(note('没有密码字段的记录'));
      final r = await repo.watchAudit().first;
      expect(r.total, 3);
      expect(r.weak.map((e) => e.record.title), ['A']);
      expect(r.reused.single.length, 2);
      expect(r.issueCount, 3);
    });
  });

  group('搜索', () {
    test('中文子串、短词、多关键词、字段值；敏感字段不入索引', () async {
      final home = await repo.createFolder('家里');
      await repo.save(note('护照放在书房抽屉左边，旁边是户口本', folderId: home, title: '证件位置'));
      await repo.save(note('学习 Flutter 的状态管理'));
      await repo.save(const RecordDraft(
        title: 'GitHub',
        fields: RecordFields(fields: [
          RecordField(type: FieldType.email, label: '邮箱', value: 'octocat@example.com'),
          RecordField(type: FieldType.password, label: '密码', value: 'UniquePasswordXYZ'),
          RecordField(type: FieldType.secret, label: 'PIN', value: '987654321'),
        ]),
      ));

      expect((await repo.search('书房抽屉')).single.title, '证件位置');
      expect((await repo.search('护照')).length, 1); // 2 个字，走 LIKE
      expect((await repo.search('flutter 管理')).length, 1);
      expect(await repo.search('flutter 护照'), isEmpty);
      expect((await repo.search('octocat')).single.title, 'GitHub');
      expect(await repo.search('UniquePasswordXYZ'), isEmpty);
      expect(await repo.search('987654321'), isEmpty);
      final rows = await db.customSelect('SELECT content FROM record_search').get();
      expect(rows.any((r) => r.read<String>('content').contains('UniquePassword')), isFalse);

      expect((await repo.searchFolders('家')).single.name, '家里');
    });

    test('特殊字符不会破坏查询', () async {
      await repo.save(note('100% 的 "引号" 和 下划线_测试'));
      expect((await repo.search('100%')).length, 1);
      expect((await repo.search('"引号"')).length, 1);
      expect((await repo.search('_')).length, 1);
      expect(await repo.search('%%%'), isEmpty);
    });
  });

  test('附件加密写盘、读取，编辑时移除会清理文件', () async {
    final bytes = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final id = await repo.save(RecordDraft(
      body: '有图',
      attachments: [AttachmentDraft.fresh(bytes: bytes, mime: 'image/jpeg', width: 10, height: 10)],
    ));
    expect((await repo.getRecord(id))!.attachmentCount, 1);
    final att = (await repo.getAttachments(id)).single;
    final file = File('${dir.path}/att/${att.uid}.bin');
    expect(await file.exists(), isTrue);
    expect(await file.readAsBytes(), isNot(bytes));
    expect(await repo.attachments.read(att.uid), bytes);

    await repo.save(RecordDraft(id: id, body: '无图'));
    expect(await file.exists(), isFalse);
    expect((await repo.getRecord(id))!.attachmentCount, 0);
  });

  test('统计', () async {
    final f = await repo.createFolder('F');
    await repo.save(note('1', folderId: f));
    await repo.save(note('2'));
    final s = await repo.watchStats().first;
    expect(s.records, 2);
    expect(s.folders, 1);
  });
}
