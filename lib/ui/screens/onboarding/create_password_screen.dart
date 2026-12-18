import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/recovery_code.dart';
import '../../../core/platform/privacy_channel.dart';
import '../../../core/security/password_strength.dart';
import '../../../core/vault/biometric_service.dart';
import '../../../data/backup/backup_service.dart';
import '../../../state/session.dart';
import '../../widgets/common.dart';
import '../../widgets/security_widgets.dart';
import 'welcome_screen.dart';

/// 设置主密码（新建保险库，或恢复码解锁后重设）。
class CreatePasswordScreen extends ConsumerStatefulWidget {
  const CreatePasswordScreen({super.key, this.restore});
  final PendingRestore? restore;

  @override
  ConsumerState<CreatePasswordScreen> createState() => _CreatePasswordScreenState();
}

class _CreatePasswordScreenState extends ConsumerState<CreatePasswordScreen> {
  final _pw = TextEditingController();
  final _confirm = TextEditingController();
  final _hint = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String _stage = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _pw.addListener(() => setState(() {}));
    _confirm.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _pw.dispose();
    _confirm.dispose();
    _hint.dispose();
    super.dispose();
  }

  bool get _valid {
    final s = PasswordStrength.evaluate(_pw.text);
    return _pw.text.length >= 8 && s.score >= 2 && _pw.text == _confirm.text;
  }

  Future<void> _create() async {
    if (!_valid || _busy) return;
    if (_hint.text.isNotEmpty && _pw.text.contains(_hint.text.trim())) {
      setState(() => _error = '提示里不能包含密码本身');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _stage = '正在生成密钥…';
    });
    try {
      final code = await ref.read(sessionProvider.notifier).create(_pw.text, hint: _hint.text);
      final restore = widget.restore;
      if (restore != null) {
        final repo = ref.read(repoProvider);
        final svc = BackupService(repo);
        await svc.import(
          restore.file,
          restore.password,
          mode: ImportMode.replace,
          onProgress: (p, stage) {
            if (mounted) setState(() => _stage = '$stage ${(p * 100).round()}%');
          },
        );
        try {
          await restore.file.delete();
        } catch (_) {}
      }
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => RecoveryCodeScreen(code: code, firstRun: true)),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '创建失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mismatch = _confirm.text.isNotEmpty && _confirm.text != _pw.text;
    final strength = PasswordStrength.evaluate(_pw.text);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(widget.restore == null ? '设置主密码' : '设置主密码并恢复')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            children: [
              Text(
                '主密码用来解锁和加密数据，不会保存在任何地方，也无法找回。'
                '一句只有你知道的话比一串符号更好记，也更难被猜到。',
                style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              TextField(
                enableIMEPersonalizedLearning: false,
                controller: _pw,
                obscureText: _obscure,
                autofocus: true,
                enableSuggestions: false,
                autocorrect: false,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: '主密码（至少 8 位）',
                  prefixIcon: const Icon(Icons.key_outlined),
                  suffixIcon: IconButton(
                    icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              StrengthMeter(password: _pw.text),
              const SizedBox(height: 20),
              TextField(
                enableIMEPersonalizedLearning: false,
                controller: _confirm,
                obscureText: _obscure,
                enableSuggestions: false,
                autocorrect: false,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: '再输入一次',
                  prefixIcon: const Icon(Icons.check_circle_outline),
                  errorText: mismatch ? '两次输入不一致' : null,
                ),
              ),
              const SizedBox(height: 20),
              TextField(
                enableIMEPersonalizedLearning: false,
                controller: _hint,
                enabled: !_busy,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: '密码提示（可选）',
                  helperText: '明文保存，锁定界面可见，不要写密码本身。',
                  helperMaxLines: 2,
                  prefixIcon: Icon(Icons.lightbulb_outline),
                ),
              ),
              if (_pw.text.isNotEmpty && strength.score < 2)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('密码太弱了，请至少达到“一般”强度。', style: TextStyle(color: cs.error)),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: TextStyle(color: cs.error)),
                ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _valid && !_busy ? _create : null,
                child: _busy
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          ),
                          const SizedBox(width: 12),
                          Flexible(child: Text(_stage, overflow: TextOverflow.ellipsis)),
                        ],
                      )
                    : Text(widget.restore == null ? '创建' : '创建并恢复备份'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 展示恢复码。首次创建时必须确认已抄写，之后提供生物识别开启选项。
class RecoveryCodeScreen extends ConsumerStatefulWidget {
  const RecoveryCodeScreen({super.key, required this.code, this.firstRun = false});
  final String code;
  final bool firstRun;

  @override
  ConsumerState<RecoveryCodeScreen> createState() => _RecoveryCodeScreenState();
}

class _RecoveryCodeScreenState extends ConsumerState<RecoveryCodeScreen> {
  bool _saved = false;

  Future<void> _done() async {
    if (widget.firstRun) {
      final bio = ref.read(biometricServiceProvider);
      if (await bio.availability() == BiometricAvailability.available && mounted) {
        final enable = await confirm(
          context,
          title: '开启生物识别解锁？',
          message: '之后可以用指纹或面容代替输入主密码。主密码仍然有效。',
          confirmText: '开启',
        );
        if (enable) {
          try {
            await ref.read(sessionProvider.notifier).enableBiometric();
          } on BiometricException catch (e) {
            if (mounted) showSnack(context, e.message);
          } catch (e) {
            if (mounted) showSnack(context, '开启失败：$e');
          }
        }
      }
    }
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final groups = RecoveryCode.format(widget.code).split('-');
    return PopScope(
      canPop: !widget.firstRun,
      child: Scaffold(
        appBar: AppBar(title: const Text('恢复码'), automaticallyImplyLeading: !widget.firstRun),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            children: [
              Text(
                '忘记主密码时，只能用这组恢复码重新设置。它只显示这一次，请抄在纸上保存。',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < groups.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 24,
                              child: Text('${i + 1}', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                            ),
                            SelectableText(
                              groups[i],
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 4,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () {
                  PrivacyChannel.copySensitive(RecoveryCode.format(widget.code), clearAfter: const Duration(seconds: 60));
                  HapticFeedback.lightImpact();
                  showSnack(context, '已复制，60 秒后清除');
                },
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('复制'),
              ),
              const SizedBox(height: 16),
              CheckboxListTile(
                value: _saved,
                onChanged: (v) => setState(() => _saved = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: const Text('我已抄下恢复码'),
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: _saved ? _done : null, child: const Text('完成')),
            ],
          ),
        ),
      ),
    );
  }
}
