import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memoisle/ui/editor/md_editing.dart';
import 'package:memoisle/ui/editor/md_inline.dart';

TextEditingValue v(String text, [int? caret, int? end]) => TextEditingValue(
      text: text,
      selection: end == null
          ? TextSelection.collapsed(offset: caret ?? text.length)
          : TextSelection(baseOffset: caret!, extentOffset: end),
    );

/// 模拟在光标处按下回车。
TextEditingValue enter(TextEditingValue old) {
  final c = old.selection.baseOffset;
  final typed = TextEditingValue(
    text: '${old.text.substring(0, c)}\n${old.text.substring(c)}',
    selection: TextSelection.collapsed(offset: c + 1),
  );
  return MarkdownListFormatter().formatEditUpdate(old, typed);
}

void main() {
  group('回车续写列表', () {
    test('无序列表、待办、编号、引用', () {
      expect(enter(v('- 苹果')).text, '- 苹果\n- ');
      expect(enter(v('  * 嵌套')).text, '  * 嵌套\n  * ');
      expect(enter(v('- [x] 已完成')).text, '- [x] 已完成\n- [ ] ');
      expect(enter(v('9. 第九')).text, '9. 第九\n10. ');
      expect(enter(v('> 引用')).text, '> 引用\n> ');
      final r = enter(v('- 苹果'));
      expect(r.selection.baseOffset, r.text.length);
    });

    test('空项上回车结束列表', () {
      final r = enter(v('- 苹果\n- '));
      expect(r.text, '- 苹果\n');
      expect(r.selection.baseOffset, r.text.length);
      expect(enter(v('- [ ] ')).text, '');
    });

    test('普通段落不受影响；在行中间回车只续写', () {
      expect(enter(v('普通一行')).text, '普通一行\n');
      final mid = enter(v('- 前半后半', 4));
      expect(mid.text, '- 前半\n- 后半');
    });
  });

  group('格式操作', () {
    test('粗体：包裹选区，再按一次取消', () {
      final a = MdActions.wrap(v('重要的事', 0, 2), '**');
      expect(a.text, '**重要**的事');
      expect(a.selection, const TextSelection(baseOffset: 2, extentOffset: 4));
      expect(MdActions.wrap(a, '**').text, '重要的事');
    });

    test('无选区时插入一对标记，光标在中间', () {
      final a = MdActions.wrap(v('ab', 1), '~~');
      expect(a.text, 'a~~~~b');
      expect(a.selection.baseOffset, 3);
    });

    test('标题循环：正文 → # → ## → ### → 正文', () {
      var x = v('标题');
      x = MdActions.heading(x);
      expect(x.text, '# 标题');
      x = MdActions.heading(x);
      expect(x.text, '## 标题');
      x = MdActions.heading(MdActions.heading(x));
      expect(x.text, '标题');
    });

    test('待办：转换多行，再按一次切换完成状态', () {
      final text = '买菜\n洗衣服';
      var x = MdActions.task(v(text, 0, text.length));
      expect(x.text, '- [ ] 买菜\n- [ ] 洗衣服');
      x = MdActions.task(x);
      expect(x.text, '- [x] 买菜\n- [x] 洗衣服');
    });

    test('列表与编号互相转换', () {
      final text = '- a\n- b';
      final n = MdActions.numbered(v(text, 0, text.length));
      expect(n.text, '1. a\n2. b');
      expect(MdActions.bullet(n).text, '- a\n- b');
      expect(MdActions.bullet(MdActions.bullet(n)).text, 'a\nb');
    });

    test('在空行上点按钮会插入对应格式', () {
      expect(MdActions.task(v('')).text, '- [ ] ');
      expect(MdActions.task(v('标题\n', 3)).text, '标题\n- [ ] ');
      expect(MdActions.bullet(v('')).text, '- ');
      expect(MdActions.numbered(v('')).text, '1. ');
      expect(MdActions.quote(v('')).text, '> ');
    });

    test('缩进与引用', () {
      expect(MdActions.indent(v('- a')).text, '  - a');
      expect(MdActions.outdent(v('  - a')).text, '- a');
      expect(MdActions.quote(v('话')).text, '> 话');
      expect(MdActions.quote(v('> 话')).text, '话');
    });

    test('分割线独占一行', () {
      expect(MdActions.insert(v('上', 1), '---', ownLine: true).text, '上\n---\n');
    });

    test('单行操作后光标留在原处附近', () {
      final x = MdActions.heading(v('标题文字', 2));
      expect(x.text, '# 标题文字');
      expect(x.selection.baseOffset, 4);
    });

    test('按行号切换待办', () {
      expect(MdActions.toggleTaskAtLine('a\n- [ ] b\n- [x] c', 1), 'a\n- [x] b\n- [x] c');
      expect(MdActions.toggleTaskAtLine('a\n- [ ] b\n- [x] c', 2), 'a\n- [ ] b\n- [ ] c');
      expect(MdActions.toggleTaskAtLine('a', 5), 'a');
    });
  });

  group('行内解析', () {
    test('粗体、斜体、删除线、代码、链接', () {
      final t = MdInline.parse('**粗** *斜* ~~删~~ `码` [链](http://x.y)');
      expect(t.map((e) => e.kind), [
        InlineKind.bold,
        InlineKind.italic,
        InlineKind.strike,
        InlineKind.code,
        InlineKind.link,
      ]);
    });

    test('不误伤蛇形命名与乘号', () {
      expect(MdInline.parse('snake_case_name'), isEmpty);
      expect(MdInline.parse('2 * 3 * 4'), isEmpty);
    });
  });
}
