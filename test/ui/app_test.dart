import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/app.dart';
import 'package:memoisle/data/db/database.dart';
import 'package:memoisle/data/models/record_field.dart';
import 'package:memoisle/data/models/record_view.dart';
import 'package:memoisle/data/repositories/attachment_store.dart';
import 'package:memoisle/data/repositories/record_repository.dart';
import 'package:memoisle/state/providers.dart';
import 'package:memoisle/state/settings.dart';
import 'package:memoisle/ui/screens/record/record_screen.dart';
import 'package:memoisle/ui/screens/search_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;
  late RecordRepository repo;

  Future<void> launch(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    db = AppDatabase(NativeDatabase.memory());
    repo = RecordRepository(db, AttachmentStore(Directory('unused')));
    await repo.save(const RecordDraft(
      title: 'GitHub',
      fields: RecordFields(fields: [
        RecordField(type: FieldType.text, label: '用户名', value: 'octocat'),
        RecordField(type: FieldType.password, label: '密码', value: 'plain-pw-1'),
      ]),
    ));
    await tester.pumpWidget(ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(prefs), repoProvider.overrideWithValue(repo)],
      child: const MemoIsleApp(),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> shutdown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    await db.close();
  }

  testWidgets('启动后直接进入主页；切到后台再回来，内容始终可见', (tester) async {
    await launch(tester);
    expect(find.text('GitHub'), findsOneWidget);

    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump(const Duration(hours: 1));
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(find.text('GitHub').hitTestable(), findsOneWidget); // 仍处于 inactive（多任务界面），没有遮挡
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('GitHub').hitTestable(), findsOneWidget);
    await shutdown(tester);
  });

  testWidgets('打开记录时密码直接显示', (tester) async {
    await launch(tester);
    await tester.tap(find.text('GitHub'));
    await tester.pumpAndSettle();
    expect(find.byType(RecordScreen), findsOneWidget);
    expect(find.text('plain-pw-1'), findsOneWidget);
    await shutdown(tester);
  });

  testWidgets('应用已打开时，桌面快捷方式立即生效', (tester) async {
    await launch(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    container.read(pendingActionProvider.notifier).set('search');
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(container.read(pendingActionProvider), isNull);
    await shutdown(tester);
  });
}
