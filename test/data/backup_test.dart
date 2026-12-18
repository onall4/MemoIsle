import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/core/crypto/bytes.dart';
import 'package:memoisle/core/crypto/kdf.dart';
import 'package:memoisle/core/util/csv.dart';
import 'package:memoisle/core/vault/vault_service.dart';
import 'package:memoisle/data/backup/backup_codec.dart';
import 'package:memoisle/data/backup/backup_service.dart';
import 'package:memoisle/data/backup/interop.dart';
import 'package:memoisle/data/db/connection.dart';
import 'package:memoisle/data/db/database.dart';
import 'package:memoisle/data/models/record_field.dart';
import 'package:memoisle/data/models/record_view.dart';
import 'package:memoisle/data/repositories/attachment_store.dart';
import 'package:memoisle/data/repositories/record_repository.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory dir;
  final dbs = <AppDatabase>[];

  setUp(() async => dir = await Directory.systemTemp.createTemp('memoisle_backup'));
  tearDown(() async {
    for (final d in dbs) {
      await d.close();
    }
    dbs.clear();
    await dir.delete(recursive: true);
  });

  RecordRepository newRepo(String name) {
    final db = openEncryptedDatabase(File('${dir.path}/$name.db'), Bytes.toHex(Bytes.random(32)));
    dbs.add(db);
    return RecordRepository(db, AttachmentStore(Directory('${dir.path}/$name-att'), Bytes.random(32)));
  }

  BackupService service(RecordRepository r) => BackupService(r, kdfParams: KdfParams.fastForTests);

  /// 根目录：一条笔记；"生活/证件" 中：一条带照片的记录；"账号" 中：一条带密码字段的记录。
  Future<void> seed(RecordRepository r) async {
    await r.save(const RecordDraft(body: '# 想法\n周末去海边'));
    final docs = await r.ensurePath(['生活', '证件']);
    await r.save(RecordDraft(
      folderId: docs,
      title: '护照',
      body: '放在书房抽屉',
      attachments: [
        AttachmentDraft.fresh(bytes: Uint8List.fromList(List.filled(70000, 3)), mime: 'image/jpeg', width: 4, height: 3),
      ],
    ));
    final acc = await r.createFolder('账号');
    await r.save(RecordDraft(
      folderId: acc,
      title: 'GitHub',
      fields: const RecordFields(fields: [
        RecordField(type: FieldType.text, label: '用户名', value: 'me'),
        RecordField(type: FieldType.password, label: '密码', value: 'pw-1-Secret!'),
        RecordField(type: FieldType.url, label: '网址', value: 'github.com'),
      ]),
    ));
  }

  test('导出后在全新保险库中完整恢复（含文件夹层级）', () async {
    final a = newRepo('a');
    await seed(a);
    final file = File('${dir.path}/backup.memoisle');
    final m = await service(a).export(file, 'backup-pass');
    expect(m.records, 3);
    expect(m.folders, 3);
    expect(m.attachments, 1);
    expect(await a.getMeta(BackupService.lastBackupKey), isNotNull);

    final b = newRepo('b');
    expect((await service(b).inspect(file, 'backup-pass')).records, 3);
    final r = await service(b).import(file, 'backup-pass');
    expect(r.added, 3);
    expect(r.attachments, 1);

    final root = await b.watchFoldersIn(null).first;
    expect(root.map((f) => f.name).toSet(), {'生活', '账号'});
    final life = root.firstWhere((f) => f.name == '生活');
    final docs = (await b.watchFoldersIn(life.id).first).single;
    expect(docs.name, '证件');
    final passport = (await b.watchRecordsIn(docs.id).first).single;
    expect(passport.attachmentCount, 1);
    final att = (await b.getAttachments(passport.id)).single;
    expect((await b.attachments.read(att.uid)).length, 70000);
    final acc = root.firstWhere((f) => f.name == '账号');
    expect((await b.watchRecordsIn(acc.id).first).single.fields.primaryPassword, 'pw-1-Secret!');
    expect((await b.search('书房抽屉')).length, 1);
    expect((await b.watchRecordsIn(null).first).single.displayTitle, '想法');
  });

  test('合并模式：不重复导入，较新的修改覆盖较旧的', () async {
    final a = newRepo('a');
    await seed(a);
    final file = File('${dir.path}/b1.memoisle');
    await service(a).export(file, 'p');

    final again = await service(a).import(file, 'p');
    expect(again.added, 0);
    expect(again.skipped, 3);
    expect((await a.watchFoldersIn(null).first).length, 2);

    final b = newRepo('b');
    await service(b).import(file, 'p');
    final rootNote = (await a.watchRecordsIn(null).first).single;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await a.save(RecordDraft(id: rootNote.id, body: '修改后的想法'));
    final file2 = File('${dir.path}/b2.memoisle');
    await service(a).export(file2, 'p');
    final r = await service(b).import(file2, 'p');
    expect(r.updated, 1);
    expect((await b.watchRecordsIn(null).first).single.body, '修改后的想法');
  });

  test('替换模式清空本机数据', () async {
    final a = newRepo('a');
    await seed(a);
    final file = File('${dir.path}/x.memoisle');
    await service(a).export(file, 'p');
    final b = newRepo('b');
    await b.createFolder('本机独有');
    await b.save(const RecordDraft(body: '本机独有'));
    await service(b).import(file, 'p', mode: ImportMode.replace);
    expect((await b.watchFoldersIn(null).first).map((f) => f.name).toSet(), {'生活', '账号'});
    expect((await b.watchRecordsIn(null).first).single.body, isNot('本机独有'));
  });

  test('错误密码、篡改与截断都会被发现', () async {
    final a = newRepo('a');
    await seed(a);
    final file = File('${dir.path}/t.memoisle');
    await service(a).export(file, 'right');

    await expectLater(service(a).inspect(file, 'wrong'), throwsA(isA<WrongSecret>()));

    final bytes = await file.readAsBytes();
    final tampered = File('${dir.path}/tampered.memoisle')
      ..writeAsBytesSync(Uint8List.fromList(bytes)..[bytes.length - 100] ^= 1);
    await expectLater(service(newRepo('c')).import(tampered, 'right'), throwsA(isA<BackupFormatException>()));

    final truncated = File('${dir.path}/trunc.memoisle')..writeAsBytesSync(bytes.sublist(0, bytes.length - 60));
    await expectLater(service(newRepo('d')).import(truncated, 'right'), throwsA(isA<BackupFormatException>()));

    final notBackup = File('${dir.path}/junk.memoisle')..writeAsStringSync('hello world, not a backup file');
    await expectLater(service(a).inspect(notBackup, 'right'), throwsA(isA<BackupFormatException>()));
  });

  group('CSV', () {
    test('解析引号、换行与转义', () {
      final rows = Csv.parse('a,b,c\r\n"x, y","多行\n文本","引""号"\n');
      expect(rows, [
        ['a', 'b', 'c'],
        ['x, y', '多行\n文本', '引"号'],
      ]);
      expect(Csv.parse(Csv.encode(rows)), rows);
    });

    test('识别 Chrome 导出', () {
      final p = Interop.parseAccountsCsv(
          '﻿name,url,username,password,note\ngithub.com,https://github.com/login,octo,pa\$\$,工作\n,,,,\n');
      expect(p.source, contains('Chrome'));
      expect(p.items.length, 1);
      expect(p.skipped, 1);
      expect(p.items.single.draft.fields.primaryPassword, 'pa\$\$');
      expect(p.items.single.draft.body, '工作');
    });

    test('Bitwarden 导出：文件夹路径变成子文件夹', () async {
      final p = Interop.parseAccountsCsv(
          'folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\n'
          '社交/海外,,login,Twitter,,,,https://x.com,bird,secret,JBSWY3DPEHPK3PXP\n');
      expect(p.source, 'Bitwarden');
      final item = p.items.single;
      expect(item.path, ['社交', '海外']);
      expect(item.draft.fields.ofType(FieldType.totp).single.value, startsWith('otpauth://totp/'));

      final r = newRepo('csv');
      final (n, rootName) = await Interop.importItems(r, p.items);
      expect(n, 1);
      final root = (await r.watchFoldersIn(null).first).single;
      expect(root.name, rootName);
      final social = (await r.watchFoldersIn(root.id).first).single;
      final overseas = (await r.watchFoldersIn(social.id).first).single;
      expect(overseas.name, '海外');
      expect((await r.watchRecordsIn(overseas.id).first).single.title, 'Twitter');
    });

    test('无法识别的 CSV 给出明确错误', () {
      expect(() => Interop.parseAccountsCsv('foo,bar\n1,2\n'), throwsFormatException);
    });

    test('导出含密码的记录为 CSV，带文件夹路径', () async {
      final r = newRepo('exp');
      await seed(r);
      final folders = {for (final f in await r.watchAllFolders().first) f.id: f};
      final csv = Interop.passwordsToCsv(await r.allRecords(), folders);
      final rows = Csv.parse(csv);
      expect(rows.length, 2);
      expect(rows[1], ['账号', 'GitHub', 'github.com', 'me', 'pw-1-Secret!', '', '']);
    });
  });

  test('Markdown 按文件夹层级导出，敏感字段不导出', () async {
    final a = newRepo('a');
    await seed(a);
    final md = Interop.toMarkdown(await a.allRecords(), await a.watchAllFolders().first);
    expect(md, contains('## 生活 / 证件'));
    expect(md, contains('放在书房抽屉'));
    expect(md, contains('周末去海边'));
    expect(md, contains('- 用户名：me'));
    expect(md.contains('pw-1-Secret!'), isFalse);
  });
}
