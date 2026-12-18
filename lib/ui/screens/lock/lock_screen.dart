import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/crypto/recovery_code.dart';
import '../../../core/security/password_strength.dart';
import '../../../core/vault/biometric_service.dart';
import '../../../core/vault/vault_service.dart';
import '../../../state/session.dart';
import '../../../state/settings.dart';
import '../../widgets/common.dart';
import '../../widgets/island_logo.dart';
import '../../widgets/security_widgets.dart';
import '../onboarding/create_password_screen.dart';

class LockScreen extends ConsumerStatefulWidget {
  const LockScreen({super.key});

  @override
  ConsumerState<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<LockScreen> with WidgetsBindingObserver {
  final _pw = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  bool _obscure = true;
  bool _showHint = false;
  String? _error;
  Timer? _ticker;
  bool _bioPrompting = false;
  final _shake = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final until = ref.read(settingsProvider).lockoutUntil;
      if (until != null && mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(settingsProvider).biometricEnabled) {
        _tryBiometric(auto: true);
      } else {
        _focus.requestFocus();
      }
    });
  }

  /// 只有真正切到后台再回来时才自动弹出生物识别；
  /// 生物识别对话框本身也会让应用短暂 inactive → resumed，不能因此反复弹出。
  bool _wasBackgrounded = false;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _pw.dispose();
    _focus.dispose();
    _shake.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _wasBackgrounded = true;
    } else if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      _tryBiometric(auto: true);
    }
  }

  Future<void> _tryBiometric({bool auto = false}) async {
    if (!ref.read(settingsProvider).biometricEnabled || _bioPrompting || _busy) return;
    _bioPrompting = true;
    try {
      await ref.read(sessionProvider.notifier).unlockWithBiometric();
    } on BiometricException catch (e) {
      if (!mounted) return;
      if (e.reason != BiometricFailure.canceled) setState(() => _error = e.message);
      _focus.requestFocus();
    } catch (e) {
      if (mounted) setState(() => _error = '解锁失败：$e');
    } finally {
      _bioPrompting = false;
    }
  }

  Future<void> _unlock() async {
    if (_pw.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).unlockWithPassword(_pw.text);
    } on WrongSecret {
      HapticFeedback.heavyImpact();
      _shake.value++;
      final n = ref.read(settingsProvider).failedAttempts;
      setState(() => _error = n >= 3 ? '密码不正确（已连续 $n 次）' : '密码不正确');
      _pw.clear();
    } on LockedOut {
      setState(() {});
    } catch (e) {
      setState(() => _error = '无法打开：$e');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _focus.requestFocus();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final settings = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    final lockout = settings.lockoutUntil;
    final remaining = lockout == null ? 0 : lockout.difference(DateTime.now()).inSeconds;
    final lockedOut = remaining > 0;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: IslandLogo(size: 64)),
                  const SizedBox(height: 12),
                  Text('MemoIsle', textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 32),
                  _ShakeX(
                    trigger: _shake,
                    child: TextField(
                      enableIMEPersonalizedLearning: false,
                      controller: _pw,
                      focusNode: _focus,
                      obscureText: _obscure,
                      // 解锁过程中只读而非禁用，避免失去焦点、键盘收起。
                      readOnly: _busy,
                      enabled: !lockedOut,
                      enableSuggestions: false,
                      autocorrect: false,
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) => _unlock(),
                      decoration: InputDecoration(
                        hintText: '主密码',
                        prefixIcon: const Icon(Icons.lock_outline),
                        errorText: _error,
                        errorMaxLines: 2,
                        suffixIcon: IconButton(
                          icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                    ),
                  ),
                  if (lockedOut)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        '尝试次数过多，请 $remaining 秒后再试',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.error),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: _busy || lockedOut ? null : _unlock,
                          child: _busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                                )
                              : const Text('解锁'),
                        ),
                      ),
                      if (settings.biometricEnabled) ...[
                        const SizedBox(width: 12),
                        SizedBox(
                          height: 52,
                          width: 56,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                            onPressed: _busy ? null : () => _tryBiometric(),
                            child: const Icon(Icons.fingerprint, size: 28),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 20),
                  if (session.hint != null)
                    TextButton(
                      onPressed: () => setState(() => _showHint = !_showHint),
                      child: Text(_showHint ? '提示：${session.hint}' : '密码提示'),
                    ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const RecoveryUnlockScreen()),
                    ),
                    child: const Text('忘记主密码'),
                  ),
                  if (session.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(session.error!, textAlign: TextAlign.center, style: TextStyle(color: cs.error)),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 输入错误时左右抖动。
class _ShakeX extends StatefulWidget {
  const _ShakeX({required this.trigger, required this.child});
  final ValueNotifier<int> trigger;
  final Widget child;

  @override
  State<_ShakeX> createState() => _ShakeXState();
}

class _ShakeXState extends State<_ShakeX> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  @override
  void initState() {
    super.initState();
    widget.trigger.addListener(_run);
  }

  void _run() => _c.forward(from: 0);

  @override
  void dispose() {
    widget.trigger.removeListener(_run);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = _c.value;
          final dx = (1 - t) * 10 * math.sin(t * 6 * math.pi);
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: widget.child,
      );
}

/// 用恢复码解锁并重设主密码。
class RecoveryUnlockScreen extends ConsumerStatefulWidget {
  const RecoveryUnlockScreen({super.key});

  @override
  ConsumerState<RecoveryUnlockScreen> createState() => _RecoveryUnlockScreenState();
}

class _RecoveryUnlockScreenState extends ConsumerState<RecoveryUnlockScreen> {
  final _code = TextEditingController();
  final _pw = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in [_code, _pw, _confirm]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    _code.dispose();
    _pw.dispose();
    _confirm.dispose();
    super.dispose();
  }

  bool get _valid =>
      RecoveryCode.isValid(_code.text) &&
      _pw.text.length >= 8 &&
      PasswordStrength.evaluate(_pw.text).score >= 2 &&
      _pw.text == _confirm.text;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider.notifier).unlockWithRecovery(_code.text, _pw.text);
      if (!mounted) return;
      // 旧恢复码继续有效；建议用户生成新的。
      final regenerate = await confirm(
        context,
        title: '主密码已重设',
        message: '建议立即生成一组新的恢复码，旧的恢复码将失效。',
        confirmText: '生成新恢复码',
      );
      if (!mounted) return;
      if (regenerate) {
        final code = await ref.read(sessionProvider.notifier).regenerateRecoveryCode();
        if (!mounted) return;
        await Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => RecoveryCodeScreen(code: code),
        ));
      } else {
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    } on WrongSecret {
      setState(() => _error = '恢复码不正确');
    } on LockedOut catch (e) {
      setState(() => _error = '尝试次数过多，请 ${e.until.difference(DateTime.now()).inSeconds} 秒后再试');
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
      appBar: AppBar(title: const Text('使用恢复码')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            '输入创建时抄下的 25 位恢复码，再设置新的主密码。数据不受影响。',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontFamily: 'monospace', letterSpacing: 1.5),
            decoration: InputDecoration(
              labelText: '恢复码',
              hintText: 'XXXXX-XXXXX-XXXXX-XXXXX-XXXXX',
              prefixIcon: const Icon(Icons.vpn_key_outlined),
              suffixIcon: RecoveryCode.isValid(_code.text) ? Icon(Icons.check_circle, color: cs.primary) : null,
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: _pw,
            obscureText: true,
            decoration: const InputDecoration(labelText: '新的主密码', prefixIcon: Icon(Icons.key_outlined)),
          ),
          const SizedBox(height: 10),
          StrengthMeter(password: _pw.text),
          const SizedBox(height: 16),
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: _confirm,
            obscureText: true,
            decoration: InputDecoration(
              labelText: '再输入一次',
              prefixIcon: const Icon(Icons.check_circle_outline),
              errorText: _confirm.text.isNotEmpty && _confirm.text != _pw.text ? '两次输入不一致' : null,
            ),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: cs.error))),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _valid && !_busy ? _submit : null,
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                : const Text('解锁并重设密码'),
          ),
        ],
      ),
    );
  }
}
