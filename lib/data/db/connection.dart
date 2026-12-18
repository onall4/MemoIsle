import 'dart:io';

import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import 'database.dart';

/// 数据库打开失败：密钥错误、文件损坏或加密库没有加载。
class DatabaseOpenException implements Exception {
  const DatabaseOpenException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 打开（或创建）加密数据库。
///
/// [keyHex] 来自 [VaultSession.databaseKeyHex]。所有 SQL 都在后台 isolate 执行。
AppDatabase openEncryptedDatabase(File file, String keyHex) {
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(keyHex)) {
    throw ArgumentError('无效的数据库密钥');
  }
  final executor = NativeDatabase.createInBackground(
    file,
    setup: (db) => applyEncryption(db, keyHex),
  );
  return AppDatabase(executor);
}

/// 未加密的内存数据库（SQLite3MC 不支持给内存库设置密钥），仅用于测试。
AppDatabase openInMemoryDatabase() => AppDatabase(NativeDatabase.memory());

/// 必须是连接上的第一条语句。
void applyEncryption(sql.Database db, String keyHex) {
  // 1. 设置密钥（ChaCha20-Poly1305，SQLite3MC 默认密码算法）。
  db.execute("PRAGMA key = '$keyHex'");

  // 2. 确认加载的是 SQLite3MultipleCiphers，而不是悄悄回退到了系统自带的普通 SQLite。
  //    普通 SQLite 会静默忽略 `PRAGMA key`，数据将以明文落盘——这里宁可拒绝打开。
  try {
    final v = db.select('SELECT sqlite3mc_version() AS v');
    if (v.isEmpty) throw const DatabaseOpenException('加密库不可用');
  } on sql.SqliteException {
    throw const DatabaseOpenException('加密数据库组件未正确加载，已拒绝以明文方式打开');
  }

  // 3. 立即读取一次，密钥错误会在这里抛出 "file is not a database"。
  try {
    db.select('SELECT count(*) FROM sqlite_master');
  } on sql.SqliteException {
    throw const DatabaseOpenException('无法解密数据库：密钥不匹配或文件已损坏');
  }

  db.execute('PRAGMA journal_mode = WAL');
  db.execute('PRAGMA synchronous = NORMAL');
  // 删除的数据用零覆盖，避免残留在空闲页中。
  db.execute('PRAGMA secure_delete = ON');
  db.execute('PRAGMA temp_store = MEMORY');
}
