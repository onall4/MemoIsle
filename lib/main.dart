import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/util/temp_files.dart';
import 'data/db/connection.dart';
import 'data/repositories/attachment_store.dart';
import 'data/repositories/record_repository.dart';
import 'state/providers.dart';
import 'state/settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('zh_CN');
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  // 清除上次运行可能遗留的临时文件（选择器副本、导出中断的文件等）。
  await TempFiles.purgeAll();

  final prefs = await SharedPreferences.getInstance();
  final support = await getApplicationSupportDirectory();
  final data = Directory(p.join(support.path, 'data'));
  await data.create(recursive: true);
  final repo = RecordRepository(
    openDatabase(File(p.join(data.path, 'memoisle.db'))),
    AttachmentStore(Directory(p.join(data.path, 'attachments'))),
  );
  unawaited(repo.maintenance().catchError((Object e) => debugPrint('maintenance: $e')));

  runApp(ProviderScope(
    // 失败的操作不应被自动重试。
    retry: (_, _) => null,
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      repoProvider.overrideWithValue(repo),
    ],
    child: const MemoIsleApp(),
  ));
}
