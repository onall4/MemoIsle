import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_actions/quick_actions.dart';

import 'state/providers.dart';
import 'state/settings.dart';
import 'ui/screens/folder/folder_screen.dart';
import 'ui/theme/app_theme.dart';

class MemoIsleApp extends ConsumerStatefulWidget {
  const MemoIsleApp({super.key});

  @override
  ConsumerState<MemoIsleApp> createState() => _MemoIsleAppState();
}

class _MemoIsleAppState extends ConsumerState<MemoIsleApp> {
  @override
  void initState() {
    super.initState();
    _initQuickActions();
  }

  /// 长按桌面图标出现的快捷方式。由根目录页面执行（见 FolderScreen）。
  Future<void> _initQuickActions() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    const qa = QuickActions();
    try {
      await qa.initialize((type) => ref.read(pendingActionProvider.notifier).set(type));
      await qa.setShortcutItems(const [
        ShortcutItem(type: 'new_record', localizedTitle: '新建记录'),
        ShortcutItem(type: 'search', localizedTitle: '搜索'),
      ]);
    } catch (e) {
      debugPrint('快捷方式初始化失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));

    return MaterialApp(
      title: 'MemoIsle',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const FolderScreen(),
    );
  }
}
