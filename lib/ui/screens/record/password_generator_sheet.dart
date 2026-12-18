import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/security/password_generator.dart';
import '../../widgets/security_widgets.dart';

/// 密码生成器。作为底部弹窗打开；[selectable] 为 true 时显示"使用此密码"并返回结果。
Future<String?> showPasswordGenerator(BuildContext context, {bool selectable = true}) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PasswordGeneratorSheet(selectable: selectable),
    );

class PasswordGeneratorSheet extends ConsumerStatefulWidget {
  const PasswordGeneratorSheet({super.key, this.selectable = true});
  final bool selectable;

  @override
  ConsumerState<PasswordGeneratorSheet> createState() => _PasswordGeneratorSheetState();
}

class _PasswordGeneratorSheetState extends ConsumerState<PasswordGeneratorSheet> {
  var _options = const GeneratorOptions();
  bool _passphrase = false;
  int _words = 5;
  late String _value = PasswordGenerator.generate(_options);

  void _regen() {
    HapticFeedback.selectionClick();
    setState(() => _value = _passphrase
        ? PasswordGenerator.passphrase(words: _words)
        : PasswordGenerator.generate(_options));
  }

  void _set(GeneratorOptions o) {
    // 至少保留一种字符类别。
    if (!o.lowercase && !o.uppercase && !o.digits && !o.symbols) return;
    _options = o;
    _regen();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('密码生成器', style: theme.textTheme.titleLarge),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      _value,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 18, height: 1.4, letterSpacing: 0.5),
                    ),
                  ),
                  IconButton(tooltip: '换一个', icon: const Icon(Icons.refresh), onPressed: _regen),
                  IconButton(
                    tooltip: '复制',
                    icon: const Icon(Icons.copy),
                    onPressed: () => copySecret(ref, context, _value),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            StrengthMeter(password: _value),
            const SizedBox(height: 16),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('随机字符'), icon: Icon(Icons.shuffle)),
                ButtonSegment(value: true, label: Text('易记短语'), icon: Icon(Icons.short_text)),
              ],
              selected: {_passphrase},
              onSelectionChanged: (s) {
                _passphrase = s.first;
                _regen();
              },
            ),
            const SizedBox(height: 8),
            if (!_passphrase) ...[
              Row(
                children: [
                  const Text('长度'),
                  Expanded(
                    child: Slider(
                      value: _options.length.toDouble(),
                      min: 8,
                      max: 64,
                      divisions: 56,
                      label: '${_options.length}',
                      onChanged: (v) => _set(_options.copyWith(length: v.round())),
                    ),
                  ),
                  SizedBox(width: 32, child: Text('${_options.length}', textAlign: TextAlign.end)),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilterChip(
                    label: const Text('a-z'),
                    selected: _options.lowercase,
                    onSelected: (v) => _set(_options.copyWith(lowercase: v)),
                  ),
                  FilterChip(
                    label: const Text('A-Z'),
                    selected: _options.uppercase,
                    onSelected: (v) => _set(_options.copyWith(uppercase: v)),
                  ),
                  FilterChip(
                    label: const Text('0-9'),
                    selected: _options.digits,
                    onSelected: (v) => _set(_options.copyWith(digits: v)),
                  ),
                  FilterChip(
                    label: const Text('!@#'),
                    selected: _options.symbols,
                    onSelected: (v) => _set(_options.copyWith(symbols: v)),
                  ),
                  FilterChip(
                    label: const Text('排除易混字符'),
                    selected: _options.excludeAmbiguous,
                    onSelected: (v) => _set(_options.copyWith(excludeAmbiguous: v)),
                  ),
                ],
              ),
            ] else
              Row(
                children: [
                  const Text('词数'),
                  Expanded(
                    child: Slider(
                      value: _words.toDouble(),
                      min: 3,
                      max: 8,
                      divisions: 5,
                      label: '$_words',
                      onChanged: (v) {
                        _words = v.round();
                        _regen();
                      },
                    ),
                  ),
                  SizedBox(width: 32, child: Text('$_words', textAlign: TextAlign.end)),
                ],
              ),
            if (widget.selectable) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: () => Navigator.pop(context, _value), child: const Text('使用此密码')),
            ],
          ],
        ),
      ),
    );
  }
}
