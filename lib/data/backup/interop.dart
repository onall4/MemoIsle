import '../../core/security/totp.dart';
import '../../core/util/csv.dart';
import '../../core/util/dates.dart';
import '../db/database.dart';
import '../models/record_field.dart';
import '../models/record_view.dart';
import '../repositories/record_repository.dart';

/// CSV 中的一行账号：所在分组路径 + 记录内容。
class CsvImportItem {
  const CsvImportItem({required this.path, required this.draft});
  final List<String> path;
  final RecordDraft draft;
}

/// CSV 导入的识别结果。
class CsvImportPreview {
  CsvImportPreview(this.items, this.source, this.skipped);
  final List<CsvImportItem> items;

  /// 识别出的来源格式（Chrome、Bitwarden 等）。
  final String source;
  final int skipped;
}

/// 与其他应用互通：从浏览器 / 密码管理器导入账号，导出 Markdown / CSV。
abstract final class Interop {
  static const _title = ['name', 'title', 'account', '名称', '标题', 'website name'];
  static const _url = ['url', 'login_uri', 'website', 'web site', 'uri', 'urls', '网址', 'origin', 'hostname'];
  static const _user = ['username', 'login_username', 'login name', 'user name', 'login', 'email', 'user', '用户名', '账号'];
  static const _pass = ['password', 'login_password', '密码'];
  static const _note = ['note', 'notes', 'extra', 'comments', 'comment', '备注'];
  static const _totp = ['totp', 'login_totp', 'otpauth', 'otp', 'one-time password'];
  static const _folder = ['folder', 'grouping', 'group', 'category', 'tags', '分组'];

  /// 解析主流密码管理器 / 浏览器导出的 CSV：
  /// Chrome、Edge、Firefox、Safari、Bitwarden、1Password、LastPass、KeePass 等。
  static CsvImportPreview parseAccountsCsv(String content) {
    final rows = Csv.parse(content);
    if (rows.length < 2) return CsvImportPreview(const [], '未知', 0);
    final header = rows.first.map((h) => h.trim().toLowerCase()).toList();

    int col(List<String> names) {
      for (final n in names) {
        final i = header.indexOf(n);
        if (i >= 0) return i;
      }
      return -1;
    }

    final cTitle = col(_title);
    final cUrl = col(_url);
    final cUser = col(_user);
    final cPass = col(_pass);
    final cNote = col(_note);
    final cTotp = col(_totp);
    final cFolder = col(_folder);
    if (cPass < 0 && cUser < 0) {
      throw const FormatException('没有找到"用户名"或"密码"列，无法识别这个 CSV');
    }

    final source = header.contains('login_uri')
        ? 'Bitwarden'
        : header.contains('grouping')
            ? 'LastPass'
            : header.contains('web site') || header.contains('login name')
                ? 'KeePass'
                : header.contains('otpauth')
                    ? '1Password'
                    : header.contains('httprealm') || header.contains('formactionorigin')
                        ? 'Firefox'
                        : (header.length <= 6 && header.contains('url') && header.contains('name'))
                            ? 'Chrome / Edge / Safari'
                            : '通用 CSV';

    String cell(List<String> r, int i) => (i >= 0 && i < r.length) ? r[i].trim() : '';

    final items = <CsvImportItem>[];
    var skipped = 0;
    for (final r in rows.skip(1)) {
      final user = cell(r, cUser);
      final pass = cell(r, cPass);
      final url = cell(r, cUrl);
      if (user.isEmpty && pass.isEmpty) {
        skipped++;
        continue;
      }
      var title = cell(r, cTitle);
      if (title.isEmpty) title = RecordFields.hostOf(url);
      if (title.isEmpty) title = user;
      String? totp;
      final rawTotp = cell(r, cTotp);
      if (rawTotp.isNotEmpty) {
        try {
          totp = TotpConfig.parse(rawTotp).toUri();
        } on FormatException {
          totp = null;
        }
      }
      final folder = cell(r, cFolder);
      items.add(CsvImportItem(
        path: folder.split(RegExp(r'[/\\]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
        draft: RecordDraft(
          title: title,
          body: cell(r, cNote),
          fields: RecordFields(fields: [
            RecordField(type: FieldType.text, label: '用户名', value: user),
            RecordField(type: FieldType.password, label: '密码', value: pass),
            if (url.isNotEmpty) RecordField(type: FieldType.url, label: '网址', value: url),
            if (totp != null) RecordField(type: FieldType.totp, label: '两步验证', value: totp),
          ]),
        ),
      ));
    }
    return CsvImportPreview(items, source, skipped);
  }

  /// 导入到一个新文件夹（例如"导入 2026-12-13"）中；来源里的分组变成子文件夹。
  static Future<(int, String)> importItems(RecordRepository repo, List<CsvImportItem> items) async {
    final rootName = '导入 ${Dates.today()}';
    final rootId = await repo.createFolder(rootName);
    for (final it in items) {
      final folderId = it.path.isEmpty ? rootId : await repo.ensurePath(it.path, parentId: rootId);
      await repo.save(RecordDraft(
        folderId: folderId,
        title: it.draft.title,
        body: it.draft.body,
        fields: it.draft.fields,
      ));
    }
    return (items.length, rootName);
  }

  /// 导出含密码字段的记录为 CSV（明文！界面上会二次确认）。格式兼容 Bitwarden / Chrome 导入。
  static String passwordsToCsv(List<RecordView> records, Map<int, FolderRow> folders) {
    final rows = <List<String>>[
      ['folder', 'name', 'login_uri', 'login_username', 'login_password', 'login_totp', 'notes'],
    ];
    for (final r in records) {
      final f = r.fields;
      final password = f.primaryPassword;
      if (password == null) continue;
      final user = f.fields
              .where((x) => !x.type.isSecret && x.type != FieldType.url && x.value.isNotEmpty)
              .firstOrNull
              ?.value ??
          '';
      final extra = f.fields
          .where((x) => x.type != FieldType.url && x.type != FieldType.totp && x.value != user && x.value != password)
          .where((x) => x.value.isNotEmpty)
          .map((x) => '${x.displayLabel}: ${x.value}')
          .join('\n');
      rows.add([
        folderPath(r.folderId, folders),
        r.displayTitle,
        f.ofType(FieldType.url).firstOrNull?.value ?? '',
        user,
        password,
        f.ofType(FieldType.totp).firstOrNull?.value ?? '',
        [r.body.trim(), extra].where((s) => s.isNotEmpty).join('\n\n'),
      ]);
    }
    return Csv.encode(rows);
  }

  /// 按文件夹层级导出全部记录为一个 Markdown 文件。敏感字段（密码等）不导出。
  static String toMarkdown(List<RecordView> records, List<FolderRow> folders) {
    final sb = StringBuffer('# MemoIsle 导出\n\n导出时间：${Dates.dateTime(DateTime.now())}\n\n');
    final byParent = <int?, List<FolderRow>>{};
    for (final f in folders) {
      byParent.putIfAbsent(f.parentId, () => []).add(f);
    }
    final recordsIn = <int?, List<RecordView>>{};
    for (final r in records) {
      recordsIn.putIfAbsent(r.folderId, () => []).add(r);
    }
    final map = {for (final f in folders) f.id: f};

    void writeRecords(int? folderId) {
      final list = (recordsIn[folderId] ?? const <RecordView>[]).toList()
        ..sort((a, b) => a.displayTitle.compareTo(b.displayTitle));
      for (final r in list) {
        sb.writeln('### ${r.displayTitle}\n');
        for (final f in r.fields.fields.where((f) => f.value.isNotEmpty)) {
          sb.writeln('- ${f.displayLabel}：${f.type.isSecret ? '（未导出）' : f.value}');
        }
        if (r.fields.fields.isNotEmpty) sb.writeln();
        if (r.body.trim().isNotEmpty) sb.writeln('${r.body.trim()}\n');
        if (r.attachmentCount > 0) sb.writeln('（${r.attachmentCount} 张照片未导出）\n');
      }
    }

    void walk(int? parentId) {
      final children = (byParent[parentId] ?? const <FolderRow>[]).toList()..sort((a, b) => a.name.compareTo(b.name));
      for (final f in children) {
        sb.writeln('## ${folderPath(f.id, map)}\n');
        writeRecords(f.id);
        walk(f.id);
      }
    }

    writeRecords(null);
    walk(null);
    return sb.toString();
  }
}
