import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 空状态：一句说明，必要时附一个操作。不放插画。
class EmptyState extends StatelessWidget {
  const EmptyState(this.message, {super.key, this.action});

  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}

/// 列表分组标题。
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing, this.padding});
  final String text;
  final Widget? trailing;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// AsyncValue 的统一渲染：加载中 / 出错 / 数据。
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({super.key, required this.value, required this.builder, this.loading});
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final Widget? loading;

  @override
  Widget build(BuildContext context) {
    return switch (value) {
      AsyncData(:final value) => builder(value),
      AsyncError(:final error) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('出错了：$error', textAlign: TextAlign.center),
          ),
        ),
      _ => value.hasValue ? builder(value.requireValue) : (loading ?? const Center(child: CircularProgressIndicator())),
    };
  }
}

void showSnack(BuildContext context, String message, {SnackBarAction? action}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), action: action, duration: const Duration(seconds: 3)));
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirmText = '确定',
  bool destructive = false,
}) async {
  final cs = Theme.of(context).colorScheme;
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
        FilledButton(
          style: destructive ? FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmText),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// 输入密码的对话框；[validator] 返回 null 表示通过，否则显示错误文本。
Future<String?> promptPassword(
  BuildContext context, {
  required String title,
  String? message,
  String label = '主密码',
  Future<String?> Function(String value)? validator,
  String confirmText = '确定',
  bool destructive = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _PasswordPrompt(
      title: title,
      message: message,
      label: label,
      validator: validator,
      confirmText: confirmText,
      destructive: destructive,
    ),
  );
}

class _PasswordPrompt extends StatefulWidget {
  const _PasswordPrompt({
    required this.title,
    this.message,
    required this.label,
    this.validator,
    required this.confirmText,
    this.destructive = false,
  });
  final String title;
  final String? message;
  final String label;
  final Future<String?> Function(String value)? validator;
  final String confirmText;
  final bool destructive;

  @override
  State<_PasswordPrompt> createState() => _PasswordPromptState();
}

class _PasswordPromptState extends State<_PasswordPrompt> {
  final _c = TextEditingController();
  final _focus = FocusNode();
  String? _error;
  bool _busy = false;
  bool _obscure = true;

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_c.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await widget.validator?.call(_c.text);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _busy = false;
        _error = err;
      });
      // 出错后全选并重新聚焦，方便直接重输。
      _c.selection = TextSelection(baseOffset: 0, extentOffset: _c.text.length);
      _focus.requestFocus();
      return;
    }
    Navigator.pop(context, _c.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.message != null) ...[Text(widget.message!), const SizedBox(height: 16)],
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: _c,
            focusNode: _focus,
            autofocus: true,
            readOnly: _busy,
            obscureText: _obscure,
            enableSuggestions: false,
            autocorrect: false,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: widget.label,
              errorText: _error,
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          style: widget.destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                )
              : null,
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(widget.confirmText),
        ),
      ],
    );
  }
}

/// 账号首字：中性底色的小方块，只用于在列表中快速辨认，不做装饰。
class InitialBox extends StatelessWidget {
  const InitialBox(this.text, {super.key, this.size = 36});
  final String text;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = text.trim();
    final letter = t.isEmpty ? '?' : String.fromCharCode(t.runes.first).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(size * 0.25)),
      child: Text(
        letter,
        style: TextStyle(color: cs.onSurfaceVariant, fontSize: size * 0.42, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 输入一行文字的对话框（新建 / 重命名文件夹）。取消返回 null。
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String confirmText = '确定',
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextPrompt(title: title, initial: initial, hint: hint, confirmText: confirmText),
    );

/// 控制器由对话框自己持有，在对话框完全关闭（含退出动画）后才释放。
class _TextPrompt extends StatefulWidget {
  const _TextPrompt({required this.title, required this.initial, required this.hint, required this.confirmText});
  final String title;
  final String initial;
  final String hint;
  final String confirmText;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final _c = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final v = _c.text.trim();
    if (v.isNotEmpty) Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          enableIMEPersonalizedLearning: false,
          controller: _c,
          autofocus: true,
          decoration: InputDecoration(hintText: widget.hint),
          onSubmitted: (_) => _submit(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: _submit, child: Text(widget.confirmText)),
        ],
      );
}
