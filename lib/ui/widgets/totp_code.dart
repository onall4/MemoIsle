import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/util/totp.dart';
import 'common.dart';

/// 实时刷新的两步验证码，带倒计时圆环，点击复制。
class TotpCodeView extends StatefulWidget {
  const TotpCodeView({super.key, required this.config, this.compact = false});
  final TotpConfig config;
  final bool compact;

  @override
  State<TotpCodeView> createState() => _TotpCodeViewState();
}

class _TotpCodeViewState extends State<TotpCodeView> {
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
      onTap: () => copyText(context, code, label: '验证码'),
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
