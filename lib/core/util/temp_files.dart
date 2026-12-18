import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 临时目录清理。
///
/// 系统相册 / 文件选择器会把用户选中的文件复制到应用缓存目录（明文！），
/// 而且不一定只复制一份（例如原图 + 压缩图）。我们在读完内容后删除这些副本，
/// 并在每次启动时清空临时目录，兜底处理异常退出时遗留的文件。
abstract final class TempFiles {
  static Future<Directory?> _dir() async {
    try {
      return await getTemporaryDirectory();
    } catch (_) {
      return null;
    }
  }

  /// 记录临时目录当前的顶层条目。
  static Future<Set<String>> snapshot() async {
    final dir = await _dir();
    if (dir == null || !await dir.exists()) return {};
    return {await for (final e in dir.list()) e.path};
  }

  /// 删除 [before] 之后新出现的顶层条目（递归）。
  static Future<void> removeNewSince(Set<String> before) async {
    final dir = await _dir();
    if (dir == null || !await dir.exists()) return;
    await for (final e in dir.list()) {
      if (before.contains(e.path)) continue;
      await _delete(e);
    }
  }

  /// 清空临时目录。启动时调用。
  static Future<void> purgeAll() async {
    final dir = await _dir();
    if (dir == null || !await dir.exists()) return;
    await for (final e in dir.list()) {
      await _delete(e);
    }
  }

  static Future<void> _delete(FileSystemEntity e) async {
    try {
      await e.delete(recursive: true);
    } catch (err) {
      debugPrint('清理临时文件失败：${e.path} $err');
    }
  }
}
