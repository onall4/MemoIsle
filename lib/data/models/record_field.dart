import 'dart:convert';

import 'package:flutter/material.dart';

/// 字段类型。字段是一种通用的记录方式（类似"属性"），不代表记录属于某个场景：
/// 账号可以是"用户名 + 密码 + 网址"，银行卡可以是"卡号 + 开户行"，
/// 东西放在哪可以是"位置"——由用户自己组合。
enum FieldType {
  text('文本', Icons.short_text),
  password('密码', Icons.key_outlined, keepsHistory: true),
  url('网址', Icons.link),
  totp('两步验证', Icons.timer_outlined, keepsHistory: true),
  phone('电话', Icons.phone_outlined),
  email('邮箱', Icons.alternate_email);

  const FieldType(this.label, this.icon, {this.keepsHistory = false});

  final String label;
  final IconData icon;

  /// 修改时保留旧值，防止改错后找不回。
  final bool keepsHistory;

  TextInputType get keyboard => switch (this) {
        FieldType.url => TextInputType.url,
        FieldType.phone => TextInputType.phone,
        FieldType.email => TextInputType.emailAddress,
        _ => TextInputType.text,
      };
}

class RecordField {
  const RecordField({required this.type, this.label = '', this.value = ''});

  final FieldType type;
  final String label;
  final String value;

  String get displayLabel => label.trim().isEmpty ? type.label : label.trim();

  RecordField copyWith({FieldType? type, String? label, String? value}) =>
      RecordField(
        type: type ?? this.type,
        label: label ?? this.label,
        value: value ?? this.value,
      );

  Map<String, Object> toJson() => {
        't': type.name,
        if (label.isNotEmpty) 'l': label,
        if (value.isNotEmpty) 'v': value,
      };

  factory RecordField.fromJson(Map<String, dynamic> j) => RecordField(
        type: FieldType.values.asNameMap()[j['t']] ?? FieldType.text,
        label: j['l'] as String? ?? '',
        value: j['v'] as String? ?? '',
      );
}

/// 字段被修改前的旧值（见 [FieldType.keepsHistory]）。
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

/// 一条记录的全部字段及历史值。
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

  /// 列表上用于辨认记录的一行：第一个非空字段的值（跳过密码和两步验证，它们不便于辨认）。
  String get summary {
    for (final f in fields) {
      if (f.type != FieldType.password && f.type != FieldType.totp && f.value.trim().isNotEmpty) {
        return f.type == FieldType.url ? hostOf(f.value) : f.value.trim();
      }
    }
    return '';
  }

  /// 进入全文索引的内容（两步验证密钥除外，没有搜索意义）。
  String get searchableText => [
        for (final f in fields)
          if (f.type != FieldType.totp && f.value.trim().isNotEmpty) '${f.displayLabel} ${f.value}',
      ].join('\n');

  static String hostOf(String url) {
    final u = url.trim();
    if (u.isEmpty) return '';
    final uri = Uri.tryParse(u.contains('://') ? u : 'https://$u');
    return uri != null && uri.host.isNotEmpty ? uri.host : u;
  }

  /// 保存时与旧版本对比：值变化的字段若需保留历史，把旧值推入历史。
  RecordFields mergedWith(RecordFields? previous, DateTime now) {
    final prev = previous ?? empty;
    final hist = <FieldHistoryItem>[];
    for (final f in fields.where((f) => f.type.keepsHistory)) {
      final old = prev.fields
          .where((p) => p.type == f.type && p.displayLabel == f.displayLabel)
          .firstOrNull;
      if (old != null && old.value.isNotEmpty && old.value != f.value) {
        hist.add(FieldHistoryItem(label: old.displayLabel, value: old.value, changedAt: now));
      }
    }
    return RecordFields(
      fields: fields,
      history: [...hist, ...prev.history].take(maxHistory).toList(),
    );
  }
}
