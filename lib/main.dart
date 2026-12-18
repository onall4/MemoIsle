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
import 'core/vault/vault_service.dart';
import 'state/session.dart';
import 'state/settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('zh_CN');
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  // 清除上次运行可能遗留的临时文件（选择器副本、导出中断的文件等）。
  await TempFiles.purgeAll();

  final prefs = await SharedPreferences.getInstance();
  // 应用私有目录：其他应用无法访问；所有内容另外经过加密。
  final support = await getApplicationSupportDirectory();
  final paths = VaultPaths(Directory(p.join(support.path, 'vault')));

  runApp(ProviderScope(
    // 失败的操作（例如解锁）不应被自动重试。
    retry: (_, _) => null,
    overrides: [
      sharedPrefsProvider.overrideWithValue(prefs),
      vaultPathsProvider.overrideWithValue(paths),
    ],
    child: const MemoIsleApp(),
  ));
}
