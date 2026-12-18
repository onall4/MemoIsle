import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/security/password_strength.dart';
import '../../../core/security/totp.dart';
import '../../../core/util/dates.dart';
import '../../../data/models/record_field.dart';
import '../../widgets/security_widgets.dart';
import 'password_generator_sheet.dart';

TotpConfig? _totp(String v) {
  try {
    return v.trim().isEmpty ? null : TotpConfig.parse(v);
  } on FormatException {
    return null;
  }
}

/// 阅读模式的字段列表：每行一个字段，右侧复制。
class FieldsView extends ConsumerWidget {
  const FieldsView({super.key, required this.fields});
  final RecordFields fields;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final visible = fields.fields.where((f) => f.value.trim().isNotEmpty).toList();
    if (visible.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          for (var i = 0; i < visible.length; i++) ...[
            if (i > 0) const Divider(indent: 14),
            _FieldViewRow(field: visible[i]),
          ],
          if (fields.history.isNotEmpty) ...[
            const Divider(),
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                dense: true,
                tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                title: Text('历史值（${fields.history.length}）',
                    style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                children: [
                  for (final h in fields.history)
                    ListTile(
                      dense: true,
                      title: MaskedText(h.value, style: theme.textTheme.bodyMedium),
                      subtitle: Text('${h.label} · ${Dates.dateTime(h.changedAt)} 更换'),
                      trailing: IconButton(
                        tooltip: '复制',
                        icon: const Icon(Icons.content_copy_outlined, size: 18),
                        onPressed: () => copySecret(ref, context, h.value, label: '旧值'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FieldViewRow extends ConsumerWidget {
  const _FieldViewRow({required this.field});
  final RecordField field;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final f = field;
    final valueStyle = theme.textTheme.bodyLarge?.copyWith(height: 1.35);

    Widget value;
    Widget? note;
    switch (f.type) {
      case FieldType.totp:
        final cfg = _totp(f.value);
        value = cfg == null
            ? Text('密钥无效', style: TextStyle(color: cs.error))
            : Align(alignment: Alignment.centerLeft, child: TotpCodeView(config: cfg));
      case FieldType.password || FieldType.secret:
        value = MaskedText(f.value, style: valueStyle);
        if (f.type == FieldType.password) {
          final s = PasswordStrength.evaluate(f.value);
          if (s.score <= 1) {
            note = Text('这个密码较弱', style: theme.textTheme.bodySmall?.copyWith(color: cs.error));
          } else if (f.changedAt != null && DateTime.now().difference(f.changedAt!).inDays > 365) {
            note = Text('已超过一年未更换', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant));
          }
        }
      default:
        value = SelectableText(f.value, style: valueStyle);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.displayLabel, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                value,
                ?note,
              ],
            ),
          ),
          if (f.type != FieldType.totp)
            IconButton(
              tooltip: '复制',
              icon: const Icon(Icons.content_copy_outlined, size: 20),
              onPressed: () => f.type.isSecret
                  ? copySecret(ref, context, f.value, label: f.displayLabel)
                  : copyPlain(context, f.value, label: f.displayLabel),
            ),
        ],
      ),
    );
  }
}

/// 编辑中的一个字段（持有输入控制器）。
class FieldEdit {
  FieldEdit(RecordField f)
      : type = f.type,
        changedAt = f.changedAt,
        label = TextEditingController(text: f.label),
        value = TextEditingController(text: f.value),
        obscure = f.type.isSecret && f.value.isNotEmpty;

  FieldType type;
  final DateTime? changedAt;
  final TextEditingController label;
  final TextEditingController value;
  bool obscure;

  RecordField toField() => RecordField(type: type, label: label.text.trim(), value: value.text, changedAt: changedAt);

  void dispose() {
    label.dispose();
    value.dispose();
  }
}

/// 编辑模式的字段行：名称、值、以及按类型提供的操作。
class FieldEditRow extends StatefulWidget {
  const FieldEditRow({super.key, required this.edit, required this.onChanged, required this.onRemove});
  final FieldEdit edit;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  State<FieldEditRow> createState() => _FieldEditRowState();
}

class _FieldEditRowState extends State<FieldEditRow> {
  FieldEdit get e => widget.edit;

  Future<void> _menu() async {
    final r = await showModalBottomSheet<Object>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('字段类型')),
              for (final t in FieldType.values)
                ListTile(
                  leading: Icon(t.icon),
                  title: Text(t.label),
                  trailing: t == e.type ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(ctx, t),
                ),
              const Divider(),
              ListTile(
                leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
                title: Text('删除字段', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == 'delete') {
      widget.onRemove();
    } else if (r is FieldType && r != e.type) {
      setState(() {
        e.type = r;
        e.obscure = false;
      });
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final secret = e.type.isSecret && e.type != FieldType.totp;
    final cfg = e.type == FieldType.totp ? _totp(e.value.text) : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(e.type.icon, size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  enableIMEPersonalizedLearning: false,
                  controller: e.label,
                  onChanged: (_) => widget.onChanged(),
                  style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                  decoration: InputDecoration(
                    hintText: e.type.label,
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                  ),
                ),
              ),
              IconButton(
                tooltip: '类型 / 删除',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.more_horiz, size: 20),
                onPressed: _menu,
              ),
            ],
          ),
          TextField(
            enableIMEPersonalizedLearning: false,
            controller: e.value,
            obscureText: secret && e.obscure,
            autocorrect: !e.type.isSecret,
            enableSuggestions: !e.type.isSecret,
            keyboardType: e.type.keyboard,
            maxLines: secret ? 1 : null,
            style: secret ? const TextStyle(fontFamily: 'monospace') : null,
            onChanged: (_) {
              setState(() {});
              widget.onChanged();
            },
            decoration: InputDecoration(
              isDense: true,
              hintText: e.type == FieldType.totp ? '密钥或 otpauth:// 链接' : null,
              errorText: e.type == FieldType.totp && e.value.text.trim().isNotEmpty && cfg == null ? '不是有效的两步验证密钥' : null,
              suffixIcon: secret
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: e.obscure ? '显示' : '隐藏',
                          icon: Icon(e.obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                          onPressed: () => setState(() => e.obscure = !e.obscure),
                        ),
                        if (e.type == FieldType.password)
                          IconButton(
                            tooltip: '生成密码',
                            icon: const Icon(Icons.casino_outlined, size: 20),
                            onPressed: () async {
                              final v = await showPasswordGenerator(context);
                              if (v == null) return;
                              e.value.text = v;
                              setState(() => e.obscure = false);
                              widget.onChanged();
                            },
                          ),
                      ],
                    )
                  : null,
            ),
          ),
          if (e.type == FieldType.password && e.value.text.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 6), child: StrengthMeter(password: e.value.text)),
          if (cfg != null)
            Padding(padding: const EdgeInsets.only(top: 6), child: TotpCodeView(config: cfg, compact: true)),
        ],
      ),
    );
  }
}

/// 选择要添加的字段：常用组合或单个类型。
Future<List<RecordField>?> pickFieldsToAdd(BuildContext context) {
  return showModalBottomSheet<List<RecordField>>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (name, items) in RecordFields.presets)
              ListTile(
                leading: const Icon(Icons.playlist_add),
                title: Text(name),
                subtitle: Text(items.map((i) => i.$2).join('、')),
                onTap: () => Navigator.pop(ctx, [for (final (t, l) in items) RecordField(type: t, label: l)]),
              ),
            const Divider(),
            for (final t in FieldType.values)
              ListTile(
                leading: Icon(t.icon),
                title: Text(t.label),
                onTap: () => Navigator.pop(ctx, [RecordField(type: t)]),
              ),
          ],
        ),
      ),
    ),
  );
}
