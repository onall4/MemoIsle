import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/security/password_strength.dart';
import '../../../core/vault/biometric_service.dart';
import '../../../core/vault/vault_service.dart';
import '../../../state/session.dart';
import '../../../state/settings.dart';
import '../../widgets/common.dart';
import '../../widgets/security_widgets.dart';
import '../onboarding/create_password_screen.dart';

class SecurityScreen extends ConsumerStatefulWidget {
  const SecurityScreen({super.key});

  @override
  ConsumerState<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends ConsumerState<SecurityScreen> {
  BiometricAvailability? _bio;

  @override
  void initState() {
    super.initState();
    ref.read(biometricServiceProvider).availability().then((v) {
      if (mounted) setState(() => _bio = v);
    });
  }

  Future<void> _toggleBiometric(bool enable) async {
    final session = ref.read(sessionProvider.notifier);
    try {
      if (enable) {
        final pw = await promptPassword(
          context,
          title: '开启生物识别',
          message: '请先输入主密码确认身份。',
          validator: (v) async => await session.verifyPassword(v) ? null : '密码不正确',
        );
        if (pw == null) return;
        await session.enableBiometric();
        if (mounted) showSnack(context, '生物识别已开启');
      } else {
        await session.disableBiometric();
      }
    } on BiometricException catch (e) {
      if (mounted) showSnack(context, e.message);
    } catch (e) {
      if (mounted) showSnack(context, '操作失败：$e');
    }
  }

  Future<void> _pick(String title, Map<int, String> options, int current, ValueChanged<int> onPick) async {
    final v = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
            ),
            RadioGroup<int>(
              groupValue: current,
              onChanged: (v) => Navigator.pop(ctx, v),
              child: Column(
                children: [
                  for (final e in options.entries) RadioListTile<int>(value: e.key, title: Text(e.value)),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (v != null) onPick(v);
  }

  Future<void> _regenerateRecovery() async {
    final session = ref.read(sessionProvider.notifier);
    final pw = await promptPassword(
      context,
      title: '重新生成恢复码',
      message: '旧恢复码将立即失效。请输入主密码确认。',
      validator: (v) async => await session.verifyPassword(v) ? null : '密码不正确',
    );
    if (pw == null || !mounted) return;
    final code = await session.regenerateRecoveryCode();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => RecoveryCodeScreen(code: code)));
  }

  Future<void> _destroy() async {
    final session = ref.read(sessionProvider.notifier);
    final ok = await confirm(
      context,
      title: '删除全部数据？',
      message: '所有文件夹、记录和照片都会从这台手机上永久删除，无法恢复。需要的话请先导出备份。',
      confirmText: '继续',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final pw = await promptPassword(
      context,
      title: '最后确认',
      message: '输入主密码以永久删除。',
      confirmText: '永久删除',
      destructive: true,
      validator: (v) async => await session.verifyPassword(v) ? null : '密码不正确',
    );
    if (pw == null) return;
    await session.destroyVault();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final cs = Theme.of(context).colorScheme;
    final bioSubtitle = switch (_bio) {
      null => '检测中…',
      BiometricAvailability.available => '用指纹或面容代替主密码',
      BiometricAvailability.notEnrolled => '请先在系统设置中录入指纹或面容',
      BiometricAvailability.unsupported => '此设备不支持',
    };

    return Scaffold(
      appBar: AppBar(title: const Text('安全与隐私')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const SectionHeader('解锁'),
          ListTile(
            leading: const Icon(Icons.password),
            title: const Text('修改主密码'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChangePasswordScreen())),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.fingerprint),
            title: const Text('生物识别解锁'),
            subtitle: Text(bioSubtitle),
            value: s.biometricEnabled,
            onChanged: _bio == BiometricAvailability.available || s.biometricEnabled ? _toggleBiometric : null,
          ),
          ListTile(
            leading: const Icon(Icons.vpn_key_outlined),
            title: const Text('重新生成恢复码'),
            subtitle: const Text('旧恢复码会失效'),
            onTap: _regenerateRecovery,
          ),
          const SectionHeader('自动上锁'),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('离开应用后'),
            trailing: Text(AppSettings.autoLockOptions[s.autoLockSeconds] ?? ''),
            onTap: () => _pick('离开应用后上锁', AppSettings.autoLockOptions, s.autoLockSeconds, n.setAutoLock),
          ),
          ListTile(
            leading: const Icon(Icons.hourglass_bottom),
            title: const Text('闲置无操作'),
            trailing: Text(AppSettings.idleLockOptions[s.idleLockMinutes] ?? ''),
            onTap: () => _pick('闲置多久后上锁', AppSettings.idleLockOptions, s.idleLockMinutes, n.setIdleLock),
          ),
          const SectionHeader('隐私'),
          ListTile(
            leading: const Icon(Icons.content_paste_off_outlined),
            title: const Text('复制密码后清除剪贴板'),

            trailing: Text(AppSettings.clipboardOptions[s.clipboardClearSeconds] ?? ''),
            onTap: () => _pick('清除剪贴板', AppSettings.clipboardOptions, s.clipboardClearSeconds, n.setClipboardClear),
          ),
          if (Platform.isAndroid)
            SwitchListTile(
              secondary: const Icon(Icons.screenshot_monitor_outlined),
              title: const Text('禁止截屏与录屏'),

              value: s.secureScreen,
              onChanged: n.setSecureScreen,
            ),
          SwitchListTile(
            secondary: const Icon(Icons.blur_on),
            title: const Text('多任务界面中遮挡内容'),
            value: s.privacyCover,
            onChanged: n.setPrivacyCover,
          ),
          const SectionHeader('危险区域'),
          ListTile(
            leading: Icon(Icons.delete_forever_outlined, color: cs.error),
            title: Text('删除全部数据', style: TextStyle(color: cs.error)),

            onTap: _destroy,
          ),
        ],
      ),
    );
  }
}

class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  final _hint = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in [_old, _new, _confirm]) {
      c.addListener(() => setState(() {}));
    }
    _hint.text = ref.read(sessionProvider).hint ?? '';
  }

  @override
  void dispose() {
    for (final c in [_old, _new, _confirm, _hint]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _valid =>
      _old.text.isNotEmpty &&
      _new.text.length >= 8 &&
      PasswordStrength.evaluate(_new.text).score >= 2 &&
      _new.text == _confirm.text;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).changePassword(_old.text, _new.text, hint: _hint.text);
      if (!mounted) return;
      Navigator.of(context).pop();
      showSnack(context, '主密码已更新');
    } on WrongSecret {
      setState(() => _error = '当前密码不正确');
    } catch (e) {
      setState(() => _error = '失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('修改主密码')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: _old,
            obscureText: true,
            decoration: const InputDecoration(labelText: '当前主密码', prefixIcon: Icon(Icons.lock_outline)),
          ),
          const SizedBox(height: 20),
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: _new,
            obscureText: true,
            decoration: const InputDecoration(labelText: '新主密码', prefixIcon: Icon(Icons.key_outlined)),
          ),
          const SizedBox(height: 10),
          StrengthMeter(password: _new.text),
          const SizedBox(height: 16),
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: _confirm,
            obscureText: true,
            decoration: InputDecoration(
              labelText: '再输入一次',
              prefixIcon: const Icon(Icons.check_circle_outline),
              errorText: _confirm.text.isNotEmpty && _confirm.text != _new.text ? '两次输入不一致' : null,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: _hint,
            maxLength: 40,
            decoration: const InputDecoration(labelText: '密码提示（可选）', prefixIcon: Icon(Icons.lightbulb_outline)),
          ),
          if (_error != null) Text(_error!, style: TextStyle(color: cs.error)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _valid && !_busy ? _submit : null,
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                : const Text('更新主密码'),
          ),
        ],
      ),
    );
  }
}
