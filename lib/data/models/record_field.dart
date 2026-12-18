import 'dart:convert';

import 'package:flutter/material.dart';

/// 字段类型。字段是一种通用的记录方式（类似"属性"），不代表记录属于某个场景：
/// 账号可以是"用户名 + 密码 + 网址"，银行卡可以是"卡号（隐藏文本）+ 开户行"，
/// 东西放在哪可以是"位置"——由用户自己组合。
enum FieldType {
  text('文本', Icons.short_text),
  password('密码', Icons.key_outlined, isSecret: true),
  secret('隐藏文本', Icons.visibility_off_outlined, isSecret: true),
  url('网址', Icons.link),
  totp('两步验证', Icons.timer_outlined, isSecret: true),
  phone('电话', Icons.phone_outlined),
  email('邮箱', Icons.alternate_email);

  const FieldType(this.label, this.icon, {this.isSecret = false});

  final String label;
  final IconData icon;

  /// 敏感字段：默认遮挡、复制后自动清空剪贴板、不进入搜索索引、导出 Markdown 时省略。
  final bool isSecret;

  TextInputType get keyboard => switch (this) {
        FieldType.url => TextInputType.url,
        FieldType.phone => TextInputType.phone,
        FieldType.email => TextInputType.emailAddress,
        _ => TextInputType.text,
      };
}

class RecordField {
  const RecordField({required this.type, this.label = '', this.value = '', this.changedAt});

  final FieldType type;
  final String label;
  final String value;

  /// 敏感字段最后一次修改的时间，用于"一年未更换"提醒。
  final DateTime? changedAt;

  String get displayLabel => label.trim().isEmpty ? type.label : label.trim();

  RecordField copyWith({FieldType? type, String? label, String? value, DateTime? Function()? changedAt}) =>
      RecordField(
        type: type ?? this.type,
        label: label ?? this.label,
        value: value ?? this.value,
        changedAt: changedAt != null ? changedAt() : this.changedAt,
      );

  Map<String, Object> toJson() => {
        't': type.name,
        if (label.isNotEmpty) 'l': label,
        if (value.isNotEmpty) 'v': value,
        if (changedAt != null) 'c': changedAt!.toUtc().toIso8601String(),
      };

  factory RecordField.fromJson(Map<String, dynamic> j) => RecordField(
        type: FieldType.values.asNameMap()[j['t']] ?? FieldType.text,
        label: j['l'] as String? ?? '',
        value: j['v'] as String? ?? '',
        changedAt: j['c'] == null ? null : DateTime.parse(j['c'] as String).toLocal(),
      );
}

/// 敏感字段被修改前的旧值，防止改错后找不回。
class FieldHistoryItem {
  const FieldHistoryItem({required this.label, required this.value, required this.changedAt});
  final String label;
  final String value;
  final DateTime changedAt;

  Map<String, Object> toJson() => {'l': label, 'v': value, 'c': changedAt.toUtc().toIso8601String()};

  factory FieldHistoryItem.fromJson(Map<String, dynamic> j) => FieldHistoryItem(
        label: j['l'] as String? ?? '',
        value: j['v'] as String? ?? '',
        changedAt: DateTime.parse(j['c'] as String).toLocal(),
      );
}

/// 一条记录的全部字段及敏感字段的历史值。
class RecordFields {
  const RecordFields({this.fields = const [], this.history = const []});

  static const maxHistory = 20;
  static const empty = RecordFields();

  final List<RecordField> fields;
  final List<FieldHistoryItem> history;

  bool get isEmpty => fields.isEmpty && history.isEmpty;

  /// 常用组合，一次添加多个字段。
  static const presets = <(String, List<(FieldType, String)>)>[
    ('账号密码', [(FieldType.text, '用户名'), (FieldType.password, '密码'), (FieldType.url, '网址')]),
  ];

  String? encode() => isEmpty
      ? null
      : jsonEncode({
          'v': 1,
          if (fields.isNotEmpty) 'f': fields.map((f) => f.toJson()).toList(),
          if (history.isNotEmpty) 'h': history.map((h) => h.toJson()).toList(),
        });

  static RecordFields decode(String? source) {
    if (source == null || source.isEmpty) return empty;
    final j = jsonDecode(source) as Map<String, dynamic>;
    return RecordFields(
      fields: (j['f'] as List? ?? const []).map((e) => RecordField.fromJson(e as Map<String, dynamic>)).toList(),
      history: (j['h'] as List? ?? const []).map((e) => FieldHistoryItem.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }

  Iterable<RecordField> ofType(FieldType t) => fields.where((f) => f.type == t && f.value.isNotEmpty);

  /// 列表上用于快速复制的密码。
  String? get primaryPassword => ofType(FieldType.password).firstOrNull?.value;

  /// 列表上用于辨认记录的一行：第一个非敏感、非空字段的值。
  String get summary {
    for (final f in fields) {
      if (!f.type.isSecret && f.value.trim().isNotEmpty) {
        return f.type == FieldType.url ? hostOf(f.value) : f.value.trim();
      }
    }
    return '';
  }

  /// 进入全文索引的内容（不含任何敏感字段）。
  String get searchableText => [
        for (final f in fields)
          if (!f.type.isSecret && f.value.trim().isNotEmpty) '${f.displayLabel} ${f.value}',
      ].join('\n');

  static String hostOf(String url) {
    final u = url.trim();
    if (u.isEmpty) return '';
    final uri = Uri.tryParse(u.contains('://') ? u : 'https://$u');
    return uri != null && uri.host.isNotEmpty ? uri.host : u;
  }

  /// 保存时与旧版本对比：敏感字段的值变化时，把旧值推入历史并更新修改时间。
  RecordFields mergedWith(RecordFields? previous, DateTime now) {
    final prev = previous ?? empty;
    final hist = <FieldHistoryItem>[];
    final merged = <RecordField>[];
    for (final f in fields) {
      if (!f.type.isSecret) {
        merged.add(f.copyWith(changedAt: () => null));
        continue;
      }
      final old = prev.fields
          .where((p) => p.type == f.type && p.displayLabel == f.displayLabel)
          .firstOrNull;
      if (old == null) {
        merged.add(f.copyWith(changedAt: () => f.value.isEmpty ? null : (f.changedAt ?? now)));
      } else if (old.value == f.value) {
        merged.add(f.copyWith(changedAt: () => old.changedAt ?? f.changedAt));
      } else {
        if (old.value.isNotEmpty) {
          hist.add(FieldHistoryItem(label: old.displayLabel, value: old.value, changedAt: now));
        }
        merged.add(f.copyWith(changedAt: () => now));
      }
    }
    return RecordFields(
      fields: merged,
      history: [...hist, ...prev.history].take(maxHistory).toList(),
    );
  }
}
