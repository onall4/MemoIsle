import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/privacy_channel.dart';
import '../../core/security/password_strength.dart';
import '../../core/security/totp.dart';
import '../../state/settings.dart';
import 'common.dart';

/// 强度颜色只分三档：弱（需要处理）、一般、够用。
Color strengthColor(BuildContext context, int score) {
  final cs = Theme.of(context).colorScheme;
  if (score <= 1) return cs.error;
  if (score == 2) return const Color(0xFFC98A12);
  return cs.primary;
}

/// 五段式强度条 + 文字说明。
class StrengthMeter extends StatelessWidget {
  const StrengthMeter({super.key, required this.password, this.showDetails = true});
  final String password;
  final bool showDetails;

  @override
  Widget build(BuildContext context) {
    final r = PasswordStrength.evaluate(password);
    final color = strengthColor(context, r.score);
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 0; i < 5; i++) ...[
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  height: 5,
                  decoration: BoxDecoration(
                    color: password.isEmpty
                        ? cs.outlineVariant
                        : i <= r.score
                            ? color
                            : cs.outlineVariant,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              if (i < 4) const SizedBox(width: 4),
            ],
          ],
        ),
        if (showDetails && password.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(children: [
              TextSpan(text: '强度：${r.label}', style: TextStyle(color: color)),
              if (r.warnings.isNotEmpty)
                TextSpan(text: '。${r.warnings.first}', style: TextStyle(color: cs.onSurfaceVariant)),
            ]),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

/// 实时刷新的两步验证码，带倒计时圆环，点击复制。
class TotpCodeView extends ConsumerStatefulWidget {
  const TotpCodeView({super.key, required this.config, this.compact = false});
  final TotpConfig config;
  final bool compact;

  @override
  ConsumerState<TotpCodeView> createState() => _TotpCodeViewState();
}

class _TotpCodeViewState extends ConsumerState<TotpCodeView> {
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _format(String code) =>
      code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code.length == 8 ? '${code.substring(0, 4)} ${code.substring(4)}' : code;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    String code;
    try {
      code = widget.config.generate(_now);
    } catch (_) {
      return Text('密钥无效', style: TextStyle(color: cs.error));
    }
    final remaining = widget.config.secondsRemaining(_now);
    final fraction = remaining / widget.config.period;
    final urgent = remaining <= 5;
    final color = urgent ? cs.error : cs.primary;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => copySecret(ref, context, code, label: '验证码'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _format(code),
              style: TextStyle(
                fontSize: widget.compact ? 16 : 28,
                fontWeight: FontWeight.w700,
                letterSpacing: widget.compact ? 1 : 3,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: widget.compact ? 16 : 24,
              height: widget.compact ? 16 : 24,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CircularProgressIndicator(
                    value: fraction,
                    strokeWidth: widget.compact ? 2 : 3,
                    color: color,
                    backgroundColor: cs.outlineVariant,
                  ),
                  if (!widget.compact)
                    Text('$remaining', style: TextStyle(fontSize: 9, color: cs.onSurfaceVariant)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 遮罩文本：默认显示圆点，点击眼睛显示明文。
class MaskedText extends StatefulWidget {
  const MaskedText(this.text, {super.key, this.style, this.monospace = true});
  final String text;
  final TextStyle? style;
  final bool monospace;

  @override
  State<MaskedText> createState() => _MaskedTextState();
}

class _MaskedTextState extends State<MaskedText> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final style = (widget.style ?? Theme.of(context).textTheme.bodyLarge)?.copyWith(
      fontFamily: widget.monospace && _visible ? 'monospace' : null,
      letterSpacing: _visible ? 0.5 : 2,
      height: 1.3,
    );
    return Row(
      children: [
        Expanded(
          child: _visible
              ? SelectableText(widget.text, style: style)
              : Text('•' * min(widget.text.length, 16), style: style, maxLines: 1),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: _visible ? '隐藏' : '显示',
          icon: Icon(_visible ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20),
          onPressed: () => setState(() => _visible = !_visible),
        ),
      ],
    );
  }
}

/// 复制敏感内容（密码、卡号等）：标记为敏感并按设置自动清除剪贴板。
void copySecret(WidgetRef ref, BuildContext context, String value, {String label = '密码'}) {
  final seconds = ref.read(settingsProvider).clipboardClearSeconds;
  PrivacyChannel.copySensitive(value, clearAfter: Duration(seconds: seconds));
  showSnack(context, seconds == 0 ? '$label已复制' : '$label已复制，$seconds 秒后清除');
}

/// 复制普通内容（用户名、网址）。
void copyPlain(BuildContext context, String value, {String label = '内容'}) {
  PrivacyChannel.copy(value);
  showSnack(context, '$label已复制');
}
