import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/core/util/dates.dart';
import 'package:memoisle/core/util/markdown.dart';
import 'package:memoisle/data/models/record_field.dart';

void main() {
  test('友好日期', () {
    final now = DateTime(2026, 3, 10, 12);
    expect(Dates.friendlyDay(DateTime(2026, 3, 10), now: now), '今天');
    expect(Dates.friendlyDay(DateTime(2026, 3, 9), now: now), '昨天');
    expect(Dates.friendlyDay(DateTime(2026, 1, 2), now: now), '1月2日');
    expect(Dates.friendlyDay(DateTime(2025, 1, 2), now: now), '2025年1月2日');
    expect(Dates.dayKey(DateTime(2026, 3, 1)), '2026-03-01');
  });

  group('Markdown 纯文本', () {
    test('去掉行首与行内标记', () {
      expect(Md.plainLine('## 标题'), '标题');
      expect(Md.plainLine('- [x] **完成**的事'), '完成的事');
      expect(Md.plainLine('1. 第一步'), '第一步');
      expect(Md.plainLine('> 引用 `代码`'), '引用 代码');
      expect(Md.plainLine('[链接](https://a.b)'), '链接');
      expect(Md.plainLines('```\ncode\n```\n---\n正文'), ['code', '正文']);
    });

    test('待办统计', () {
      expect(Md.taskCount('- [x] a\n- [ ] b\n  * [X] c\n普通'), (2, 3));
    });
  });

  group('RecordFields', () {
    test('编码往返', () {
      const f = RecordFields(fields: [
        RecordField(type: FieldType.text, label: '用户名', value: '张三'),
        RecordField(type: FieldType.password, label: '密码', value: 'p'),
      ]);
      final g = RecordFields.decode(f.encode());
      expect(g.fields.length, 2);
      expect(g.fields[0].value, '张三');
      expect(g.fields[1].type, FieldType.password);
      expect(g.fields[1].value, 'p');
      expect(RecordFields.decode(null).isEmpty, isTrue);
      expect(RecordFields.empty.encode(), isNull);
    });

    test('摘要跳过密码；搜索文本包含密码但不含两步验证密钥', () {
      const f = RecordFields(fields: [
        RecordField(type: FieldType.password, label: '密码', value: '6222'),
        RecordField(type: FieldType.totp, label: '两步验证', value: 'JBSWY3DPEHPK3PXP'),
        RecordField(type: FieldType.url, label: '网址', value: 'https://github.com/login'),
        RecordField(type: FieldType.text, label: '位置', value: '书房'),
      ]);
      expect(f.summary, 'github.com');
      expect(f.searchableText, contains('密码 6222'));
      expect(f.searchableText, isNot(contains('JBSWY3DPEHPK3PXP')));
      expect(f.searchableText, contains('位置 书房'));
    });

    test('密码字段历史最多保留 20 条', () {
      var prev = const RecordFields(fields: [RecordField(type: FieldType.password, label: '密码', value: 'p0')]);
      for (var i = 1; i <= 25; i++) {
        prev = RecordFields(fields: [RecordField(type: FieldType.password, label: '密码', value: 'p$i')])
            .mergedWith(prev, DateTime(2026, 1, i));
      }
      expect(prev.history.length, RecordFields.maxHistory);
      expect(prev.history.first.value, 'p24');
    });

    test('普通字段不记录历史', () {
      const prev = RecordFields(fields: [RecordField(type: FieldType.text, label: '位置', value: '客厅')]);
      final next = const RecordFields(fields: [RecordField(type: FieldType.text, label: '位置', value: '卧室')])
          .mergedWith(prev, DateTime(2026));
      expect(next.history, isEmpty);
    });
  });
}
