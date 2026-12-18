import 'dart:io';

import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'database.dart';

/// 打开（或创建）数据库。所有 SQL 都在后台 isolate 执行。
AppDatabase openDatabase(File file) => AppDatabase(NativeDatabase.createInBackground(file, setup: _setup));

void _setup(sql.Database db) {
  db.execute('PRAGMA journal_mode = WAL');
  db.execute('PRAGMA synchronous = NORMAL');
  db.execute('PRAGMA temp_store = MEMORY');
}
