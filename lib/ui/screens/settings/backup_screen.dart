import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/security/password_strength.dart';
import '../../../core/util/dates.dart';
import '../../../core/vault/vault_service.dart';
import '../../../data/backup/backup_codec.dart';
import '../../../data/backup/backup_service.dart';
import '../../../data/backup/interop.dart';
import '../../../state/providers.dart';
import '../../../state/session.dart';
import '../../../state/settings.dart';
import '../../lock_guard.dart';
import '../../widgets/common.dart';
import '../../widgets/security_widgets.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  // ───────────── 导出加密备份 ─────────────

  Future<void> _export() async {
    final password = await showDialog<String>(context: context, builder: (_) => const _BackupPasswordDialog());
    if (password == null || !mounted) return;

    final dir = await getTemporaryDirectory();
    final stamp = Dates.dayKey(DateTime.now()).replaceAll('-', '');
    final file = File(p.join(dir.path, 'MemoIsle-$stamp.${BackupFormat.extension}'));
    final svc = ref.read(backupServiceProvider);
    final progress = ValueNotifier<(double, String)>((0, '准备中'));
    if (!mounted) return;
    _showProgress('正在生成加密备份', progress);
    try {
      final m = await svc.export(file, password, onProgress: (v, s) => progress.value = (v, s));
      if (!mounted) return;
      Navigator.of(context).pop(); // 进度框
      await _deliver(file, '${m.records} 条记录、${m.attachments} 张照片');
    } catch (e) {
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, '备份失败：$e');
      }
    } finally {
      progress.dispose();
    }
  }

  /// 让用户选择保存位置或分享出去；完成后删除临时文件。
  Future<void> _deliver(File file, String summary) async {
    final size = await file.length();
    if (!mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('备份已生成'),
              subtitle: Text('$summary，${_size(size)}'),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.save_alt),
              title: const Text('保存到文件'),
              subtitle: const Text('选择手机存储、U 盘或网盘目录'),
              onTap: () => Navigator.pop(ctx, 'save'),
            ),
            ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('分享到…'),
              subtitle: const Text('发送到电脑、网盘或其他应用（文件已加密）'),
              onTap: () => Navigator.pop(ctx, 'share'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    try {
      if (choice == 'save') {
        final bytes = await file.readAsBytes();
        final uri = await LockGuard.run(() => FilePicker.saveFile(
              fileName: p.basename(file.path),
              bytes: bytes,
              dialogTitle: '保存加密备份',
            ));
        if (uri != null && mounted) showSnack(context, '已保存');
      } else if (choice == 'share') {
        if (!mounted) return;
        final box = context.findRenderObject() as RenderBox?;
        await LockGuard.run(() => SharePlus.instance.share(ShareParams(
              files: [XFile(file.path, mimeType: 'application/octet-stream')],
              subject: 'MemoIsle 加密备份',
              sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
            )));
      }
    } catch (e) {
      if (mounted) showSnack(context, '操作失败：$e');
    } finally {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  // ───────────── 从备份恢复 ─────────────

  Future<File?> _pickToTemp(String name, {List<String>? extensions}) async {
    final picked = await LockGuard.run(() => FilePicker.pickFile(
          type: extensions == null ? FileType.any : FileType.custom,
          allowedExtensions: extensions,
        ));
    if (picked == null) return null;
    final tmp = File(p.join((await getTemporaryDirectory()).path, name));
    final sink = tmp.openWrite();
    await sink.addStream(picked.readAsByteStream());
    await sink.close();
    // 文件选择器自己缓存的副本（可能是明文 CSV）立即清除。
    await FilePicker.clearTemporaryFiles().catchError((_) {});
    return tmp;
  }

  Future<void> _restore() async {
    final file = await _pickToTemp('import.memoisle');
    if (file == null || !mounted) return;
    final svc = ref.read(backupServiceProvider);
    BackupManifest? manifest;
    String? password;
    await promptPassword(
      context,
      title: '输入备份密码',
      label: '备份密码',
      confirmText: '验证',
      validator: (pw) async {
        try {
          manifest = await svc.inspect(file, pw);
          password = pw;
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
    if (manifest == null || password == null || !mounted) {
      await file.delete().catchError((_) => file);
      return;
    }
    final m = manifest!;
    final mode = await showDialog<ImportMode>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('恢复备份'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('备份时间：${m.createdAt == null ? '未知' : Dates.dateTime(m.createdAt!)}'),
            Text('包含 ${m.folders} 个文件夹、${m.records} 条记录、${m.attachments} 张照片'),
            const SizedBox(height: 16),
            const Text('合并：保留本机数据，加入备份中的新内容；同一条记录保留较新的版本。'),
            const SizedBox(height: 8),
            const Text('替换：清空本机数据后完整恢复备份。'),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(ctx, ImportMode.replace), child: const Text('替换')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ImportMode.merge), child: const Text('合并')),
        ],
      ),
    );
    if (mode == null || !mounted) {
      await file.delete().catchError((_) => file);
      return;
    }
    if (mode == ImportMode.replace) {
      final sure = await confirm(
        context,
        title: '确定替换？',
        message: '本机现有的全部记录将被删除，并以备份内容替换。',
        confirmText: '替换',
        destructive: true,
      );
      if (!sure || !mounted) return;
    }
    final progress = ValueNotifier<(double, String)>((0, '准备中'));
    _showProgress('正在恢复', progress);
    try {
      final r = await svc.import(file, password!, mode: mode, onProgress: (v, s) => progress.value = (v, s));
      if (!mounted) return;
      Navigator.of(context).pop();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('恢复完成'),
          content: Text('新增 ${r.added} 条，更新 ${r.updated} 条，跳过 ${r.skipped} 条，恢复照片 ${r.attachments} 张。'),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('好'))],
        ),
      );
    } catch (e) {
      if (mounted) {
        Navigator.of(context).pop();
        showSnack(context, '恢复失败：$e');
      }
    } finally {
      progress.dispose();
      await file.delete().catchError((_) => file);
    }
  }

  // ───────────── 互通：CSV / Markdown ─────────────

  Future<void> _importCsv() async {
    final file = await _pickToTemp('import.csv', extensions: ['csv', 'txt']);
    if (file == null || !mounted) return;
    try {
      final content = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      final preview = Interop.parseAccountsCsv(content);
      if (!mounted) return;
      if (preview.items.isEmpty) {
        showSnack(context, '没有找到可导入的账号');
        return;
      }
      final ok = await confirm(
        context,
        title: '导入 ${preview.items.length} 个账号？',
        message: '识别为 ${preview.source}${preview.skipped > 0 ? '，跳过 ${preview.skipped} 行空数据' : ''}。'
            '会放进一个新文件夹，原来的分组变成子文件夹。\n\n导入后请删除那份 CSV 文件，它是明文。',
        confirmText: '导入',
      );
      if (!ok || !mounted) return;
      final (n, folder) = await Interop.importItems(ref.read(repoProvider), preview.items);
      if (mounted) showSnack(context, '已导入 $n 个账号到“$folder”');
    } on FormatException catch (e) {
      if (mounted) showSnack(context, e.message);
    } finally {
      await file.delete().catchError((_) => file);
    }
  }

  Future<void> _exportMarkdown() async {
    final repo = ref.read(repoProvider);
    final records = await repo.allRecords();
    final folders = await repo.watchAllFolders().first;
    if (!mounted) return;
    if (records.isEmpty) {
      showSnack(context, '还没有记录');
      return;
    }
    final ok = await confirm(
      context,
      title: '导出为 Markdown？',
      message: '按文件夹层级导出全部记录。导出的文件是明文；密码等隐藏字段不会导出。',
      confirmText: '导出',
    );
    if (!ok) return;
    final md = Interop.toMarkdown(records, folders);
    await _saveBytes('MemoIsle-${Dates.today()}.md', Uint8List.fromList(utf8.encode(md)), 'text/markdown');
  }

  Future<void> _exportCsv() async {
    final session = ref.read(sessionProvider.notifier);
    final ok = await confirm(
      context,
      title: '导出明文密码？',
      message: '会生成包含全部密码的明文 CSV 文件（可导入 Bitwarden、Chrome 等），只在迁移时使用，用完立即删除。',
      confirmText: '继续',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final pw = await promptPassword(
      context,
      title: '验证主密码',
      validator: (v) async => await session.verifyPassword(v) ? null : '密码不正确',
    );
    if (pw == null) return;
    final repo = ref.read(repoProvider);
    final folders = {for (final f in await repo.watchAllFolders().first) f.id: f};
    final csv = Interop.passwordsToCsv(await repo.allRecords(), folders);
    await _saveBytes('MemoIsle-passwords-${Dates.today()}.csv', Uint8List.fromList(utf8.encode('\uFEFF$csv')), 'text/csv');
  }

  Future<void> _saveBytes(String name, Uint8List bytes, String mime) async {
    try {
      final uri = await LockGuard.run(() => FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime));
      if (uri != null && mounted) showSnack(context, '已保存');
    } catch (e) {
      if (mounted) showSnack(context, '保存失败：$e');
    }
  }

  void _showProgress(String title, ValueNotifier<(double, String)> progress) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(title),
          content: ValueListenableBuilder(
            valueListenable: progress,
            builder: (_, v, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: v.$1 <= 0 ? null : v.$1, borderRadius: BorderRadius.circular(4)),
                const SizedBox(height: 12),
                Text(v.$2),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final last = ref.watch(lastBackupProvider).value;
    final reminder = ref.watch(settingsProvider.select((s) => s.backupReminderDays));
    return Scaffold(
      appBar: AppBar(title: const Text('备份、导入与导出')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              '数据只保存在这台手机上。定期导出加密备份，存到电脑或网盘；没有备份密码谁也打不开。',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.upload_file),
            title: const Text('导出加密备份'),
            subtitle: Text(
              last == null ? '还没有备份过' : '上次：${Dates.dateTime(last)}',
              style: last == null ? TextStyle(color: cs.error) : null,
            ),
            onTap: _export,
          ),
          ListTile(
            leading: const Icon(Icons.settings_backup_restore),
            title: const Text('从备份恢复'),
            subtitle: const Text('选择 .memoisle 文件'),
            onTap: _restore,
          ),
          ListTile(
            leading: const Icon(Icons.notifications_none),
            title: const Text('备份提醒'),
            trailing: Text(AppSettings.reminderOptions[reminder] ?? ''),
            onTap: () async {
              final v = await showModalBottomSheet<int>(
                context: context,
                builder: (ctx) => SafeArea(
                  child: RadioGroup<int>(
                    groupValue: reminder,
                    onChanged: (v) => Navigator.pop(ctx, v),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final e in AppSettings.reminderOptions.entries)
                          RadioListTile<int>(value: e.key, title: Text(e.value)),
                      ],
                    ),
                  ),
                ),
              );
              if (v != null) ref.read(settingsProvider.notifier).setBackupReminder(v);
            },
          ),
          const Divider(),
          const SectionHeader('与其他应用互通'),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('导入密码（CSV）'),
            subtitle: const Text('来自 Chrome、Edge、Safari、Firefox、Bitwarden、1Password、LastPass、KeePass'),
            onTap: _importCsv,
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('导出为 Markdown'),
            subtitle: const Text('按文件夹层级，明文，不含密码'),
            onTap: _exportMarkdown,
          ),
          ListTile(
            leading: const Icon(Icons.output),
            title: const Text('导出密码（明文 CSV）'),
            subtitle: const Text('迁移到其他密码管理器时使用'),
            onTap: _exportCsv,
          ),
        ],
      ),
    );
  }
}

/// 设置备份密码（输入两次）。
class _BackupPasswordDialog extends StatefulWidget {
  const _BackupPasswordDialog();

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _a.addListener(() => setState(() {}));
    _b.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  bool get _ok => _a.text.length >= 8 && _a.text == _b.text && PasswordStrength.evaluate(_a.text).score >= 2;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('设置备份密码'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('恢复时需要这个密码。可以和主密码相同，但务必记住。'),
            const SizedBox(height: 16),
            TextField(
              enableIMEPersonalizedLearning: false,
              controller: _a,
              obscureText: _obscure,
              autofocus: true,
              decoration: InputDecoration(
                labelText: '备份密码',
                suffixIcon: IconButton(
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            const SizedBox(height: 8),
            StrengthMeter(password: _a.text, showDetails: false),
            const SizedBox(height: 12),
            TextField(
              enableIMEPersonalizedLearning: false,
              controller: _b,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: '再输入一次',
                errorText: _b.text.isNotEmpty && _a.text != _b.text ? '两次输入不一致' : null,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _ok ? () => Navigator.pop(context, _a.text) : null, child: const Text('开始备份')),
      ],
    );
  }
}
