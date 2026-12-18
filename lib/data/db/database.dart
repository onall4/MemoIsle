import 'package:drift/drift.dart';

part 'database.g.dart';

/// 文件夹：可以无限嵌套，像资源管理器一样组织记录。
@DataClassName('FolderRow')
class Folders extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// 全局唯一 ID，用于备份导入时的去重与合并。
  TextColumn get uid => text().unique()();

  /// 为空表示位于根目录。
  IntColumn get parentId => integer().nullable()();
  TextColumn get name => text()();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  /// 非空表示在回收站中。同一次删除的文件夹与记录共用同一个时间戳。
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// 记录：标题 + Markdown 正文 + 可选字段（用户名、密码、网址……）+ 照片。
@DataClassName('RecordRow')
class Records extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text().unique()();

  /// 所在文件夹，为空表示根目录。
  IntColumn get folderId => integer().nullable()();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get body => text().withDefault(const Constant(''))();

  /// 字段与历史值的 JSON，见 RecordFields。
  TextColumn get fields => text().nullable()();
  BoolColumn get pinned => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();
}

/// 附件元数据；文件本身单独加密存放在 attachments/ 目录。
@DataClassName('AttachmentRow')
class Attachments extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get uid => text().unique()();
  IntColumn get recordId => integer().references(Records, #id, onDelete: KeyAction.cascade)();
  TextColumn get mime => text()();
  IntColumn get size => integer()();
  IntColumn get width => integer().nullable()();
  IntColumn get height => integer().nullable()();
  IntColumn get position => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
}

/// 加密数据库中的小型键值表（例如上次备份时间）。
@DataClassName('MetaRow')
class Meta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(tables: [Folders, Records, Attachments, Meta])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await createSearchIndex();
          await customStatement('CREATE INDEX IF NOT EXISTS idx_records_folder ON records(folder_id)');
          await customStatement('CREATE INDEX IF NOT EXISTS idx_records_updated ON records(updated_at)');
          await customStatement('CREATE INDEX IF NOT EXISTS idx_folders_parent ON folders(parent_id)');
          await customStatement('CREATE INDEX IF NOT EXISTS idx_attachments_record ON attachments(record_id)');
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  /// 全文索引：trigram 分词器能对中文做子串匹配（无需分词词典）。
  /// 索引本身也在加密数据库中。只收录非敏感文本，绝不包含密码。
  Future<void> createSearchIndex() => customStatement(
        "CREATE VIRTUAL TABLE IF NOT EXISTS record_search USING fts5(title, content, tokenize = 'trigram')",
      );
}
