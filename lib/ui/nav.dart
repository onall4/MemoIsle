import 'package:flutter/material.dart';

import 'screens/folder/folder_screen.dart';
import 'screens/record/record_screen.dart';
import 'screens/search_screen.dart';

/// 统一的页面跳转入口。
abstract final class Nav {
  /// 每个文件夹页面的路由名，用于面包屑跳回某一级。
  static String folderRoute(int id) => 'folder:$id';

  static Future<void> openFolder(BuildContext context, int id) => Navigator.of(context).push(MaterialPageRoute(
        settings: RouteSettings(name: folderRoute(id)),
        builder: (_) => FolderScreen(folderId: id),
      ));

  /// 回到路径中的某一级；[id] 为空表示根目录。
  static void popToFolder(BuildContext context, int? id) => Navigator.of(context)
      .popUntil((r) => id == null ? r.isFirst : (r.settings.name == folderRoute(id) || r.isFirst));

  static Future<void> openRecord(BuildContext context, int id) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => RecordScreen(id: id)));

  static Future<void> newRecord(BuildContext context, {int? folderId}) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => RecordScreen(folderId: folderId)));

  static Future<void> search(BuildContext context) => Navigator.of(context).push(PageRouteBuilder(
        pageBuilder: (_, _, _) => const SearchScreen(),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
      ));
}
