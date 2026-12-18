import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backup/backup_service.dart';
import '../data/db/database.dart';
import '../data/models/record_view.dart';
import '../data/repositories/record_repository.dart';
import 'settings.dart';

/// 在 main() 中注入。
final repoProvider = Provider<RecordRepository>((ref) => throw UnimplementedError());

/// 某个文件夹（null 为根目录）下的子文件夹。
final foldersInProvider = StreamProvider.autoDispose.family<List<FolderView>, int?>(
  (ref, parentId) => ref.watch(repoProvider).watchFoldersIn(parentId),
);

/// 某个文件夹（null 为根目录）下的记录，按设置中的排序方式。
final recordsInProvider = StreamProvider.autoDispose.family<List<RecordView>, int?>((ref, folderId) {
  final sort = ref.watch(settingsProvider.select((s) => s.sortMode));
  return ref.watch(repoProvider).watchRecordsIn(folderId, sort: sort);
});

/// 全部文件夹，id → 行。用于显示路径、选择移动目标。
final folderMapProvider = StreamProvider.autoDispose<Map<int, FolderRow>>(
  (ref) => ref.watch(repoProvider).watchAllFolders().map((l) => {for (final f in l) f.id: f}),
);

final recordProvider = StreamProvider.autoDispose.family<RecordView?, int>(
  (ref, id) => ref.watch(repoProvider).watchRecord(id),
);

final attachmentsProvider = StreamProvider.autoDispose.family<List<AttachmentRow>, int>(
  (ref, id) => ref.watch(repoProvider).watchAttachments(id),
);

final statsProvider = StreamProvider.autoDispose<RecordStats>(
  (ref) => ref.watch(repoProvider).watchStats(),
);

final trashProvider = StreamProvider.autoDispose<List<TrashItem>>(
  (ref) => ref.watch(repoProvider).watchTrash(),
);

final lastBackupProvider = StreamProvider.autoDispose<DateTime?>((ref) => ref
    .watch(repoProvider)
    .watchMeta(BackupService.lastBackupKey)
    .map((v) => v == null ? null : DateTime.tryParse(v)?.toLocal()));

final backupServiceProvider = Provider.autoDispose<BackupService>(
  (ref) => BackupService(ref.watch(repoProvider)),
);

/// 通过桌面快捷方式启动时要执行的动作。
class PendingActionNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? action) => state = action;

  String? take() {
    final a = state;
    state = null;
    return a;
  }
}

final pendingActionProvider = NotifierProvider<PendingActionNotifier, String?>(PendingActionNotifier.new);
