import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/vault/vault_service.dart';
import '../../../data/backup/backup_codec.dart';
import '../../lock_guard.dart';
import '../../widgets/common.dart';
import '../../widgets/island_logo.dart';
import 'create_password_screen.dart';

/// 首次启动：创建保险库，或从备份恢复。
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(flex: 3),
              const Center(child: IslandLogo(size: 72)),
              const SizedBox(height: 20),
              Text('MemoIsle', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
              const SizedBox(height: 10),
              Text(
                '用文件夹整理账号密码、笔记和各种需要记住的事。\n数据加密后只保存在这台手机上，不联网。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              const Spacer(flex: 4),
              FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const CreatePasswordScreen()),
                ),
                child: const Text('开始使用'),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: () => _restore(context), child: const Text('从备份恢复')),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _restore(BuildContext context) async {
    final picked = await LockGuard.run(() => FilePicker.pickFile(dialogTitle: '选择 .memoisle 备份文件'));
    if (picked == null || !context.mounted) return;
    // 复制到私有临时目录（Android 上选到的可能是 content:// 链接）。
    final tmp = File(p.join((await getTemporaryDirectory()).path, 'restore.memoisle'));
    final sink = tmp.openWrite();
    await sink.addStream(picked.readAsByteStream());
    await sink.close();
    await FilePicker.clearTemporaryFiles().catchError((_) {});
    if (!context.mounted) return;

    String? backupPassword;
    await promptPassword(
      context,
      title: '输入备份密码',
      message: '这是导出备份时设置的密码。',
      label: '备份密码',
      confirmText: '验证',
      validator: (pw) async {
        try {
          final reader = await BackupReader.open(tmp, pw);
          await reader.close();
          backupPassword = pw;
          return null;
        } on WrongSecret {
          return '密码不正确';
        } on BackupFormatException catch (e) {
          return e.message;
        } on FormatException catch (e) {
          return e.message;
        }
      },
    );
    if (backupPassword == null || !context.mounted) return;
    showSnack(context, '备份密码正确。接下来为这台手机设置主密码');
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CreatePasswordScreen(restore: PendingRestore(tmp, backupPassword!)),
    ));
  }
}

/// 尚未执行的恢复任务：在保险库创建后导入。
class PendingRestore {
  const PendingRestore(this.file, this.password);
  final File file;
  final String password;
}
