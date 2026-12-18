import 'package:flutter/material.dart';

import 'md_inline.dart';

/// 阅读模式的 Markdown 渲染：隐藏标记符号，待办可以直接点击勾选。
///
/// 段落内的换行按原样保留——记录不是排版文档，用户敲的换行就是想要的换行。
class MarkdownView extends StatelessWidget {
  const MarkdownView(this.text, {super.key, this.onToggleTask, this.style});

  final String text;

  /// 参数为待办所在的行号（从 0 开始）。
  final void Function(int line)? onToggleTask;
  final TextStyle? style;

  static final _heading = RegExp(r'^(#{1,6})\s+(.*)$');
  static final _task = RegExp(r'^(\s*)[-*+]\s+\[([ xX])\]\s+(.*)$');
  static final _bullet = RegExp(r'^(\s*)[-*+]\s+(.*)$');
  static final _ordered = RegExp(r'^(\s*)(\d+[.)])\s+(.*)$');
  static final _quote = RegExp(r'^\s*>\s?(.*)$');
  static final _hr = RegExp(r'^\s*(---+|\*\*\*+|___+)\s*$');
  static final _fence = RegExp(r'^\s*```');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final base = style ?? theme.textTheme.bodyLarge!;
    final blocks = <Widget>[];
    final lines = text.split('\n');
    final para = <String>[];

    Text rich(String s, TextStyle st) => Text.rich(TextSpan(style: st, children: MdInline.render(s, st, cs)));

    void flushPara() {
      if (para.isEmpty) return;
      blocks.add(Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: rich(para.join('\n'), base)));
      para.clear();
    }

    double indentOf(String spaces) => (spaces.replaceAll('\t', '  ').length ~/ 2) * 18.0;

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      if (_fence.hasMatch(line)) {
        flushPara();
        final code = <String>[];
        i++;
        while (i < lines.length && !_fence.hasMatch(lines[i])) {
          code.add(lines[i]);
          i++;
        }
        i++; // 跳过结束围栏
        blocks.add(Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(8)),
          child: Text(code.join('\n'), style: base.copyWith(fontFamily: 'monospace', fontSize: (base.fontSize ?? 16) * 0.9)),
        ));
        continue;
      }
      if (line.trim().isEmpty) {
        flushPara();
        blocks.add(const SizedBox(height: 8));
      } else if (_hr.hasMatch(line)) {
        flushPara();
        blocks.add(const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Divider()));
      } else if (_heading.firstMatch(line) case final m?) {
        flushPara();
        final level = m[1]!.length;
        final size = (base.fontSize ?? 16) * const [1.45, 1.3, 1.15, 1.05, 1.0, 1.0][level - 1];
        blocks.add(Padding(
          padding: EdgeInsets.only(top: level <= 2 ? 12 : 8, bottom: 4),
          child: rich(m[2]!, base.copyWith(fontSize: size, fontWeight: FontWeight.w700, height: 1.35)),
        ));
      } else if (_task.firstMatch(line) case final m?) {
        flushPara();
        final done = m[2] != ' ';
        final lineIndex = i;
        blocks.add(Padding(
          padding: EdgeInsets.only(left: indentOf(m[1]!)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: onToggleTask == null ? null : () => onToggleTask!(lineIndex),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 3, 10, 3),
                  child: Icon(
                    done ? Icons.check_box : Icons.check_box_outline_blank,
                    size: 22,
                    color: done ? cs.primary : cs.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: rich(
                    m[3]!,
                    done ? base.copyWith(color: cs.onSurfaceVariant, decoration: TextDecoration.lineThrough) : base,
                  ),
                ),
              ),
            ],
          ),
        ));
      } else if (_ordered.firstMatch(line) case final m?) {
        flushPara();
        blocks.add(_listItem(indentOf(m[1]!), Text(m[2]!, style: base.copyWith(color: cs.onSurfaceVariant)), rich(m[3]!, base)));
      } else if (_bullet.firstMatch(line) case final m?) {
        flushPara();
        final level = indentOf(m[1]!) ~/ 18;
        blocks.add(_listItem(
          indentOf(m[1]!),
          Text(level.isEven ? '•' : '◦', style: base.copyWith(color: cs.onSurfaceVariant)),
          rich(m[2]!, base),
        ));
      } else if (_quote.firstMatch(line) case final m?) {
        flushPara();
        final quoted = <String>[m[1]!];
        while (i + 1 < lines.length && _quote.hasMatch(lines[i + 1])) {
          i++;
          quoted.add(_quote.firstMatch(lines[i])![1]!);
        }
        blocks.add(Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(border: Border(left: BorderSide(color: cs.outline, width: 3))),
          child: rich(quoted.join('\n'), base.copyWith(color: cs.onSurfaceVariant)),
        ));
      } else {
        para.add(line);
      }
      i++;
    }
    flushPara();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: blocks);
  }

  Widget _listItem(double indent, Widget marker, Widget content) => Padding(
        padding: EdgeInsets.only(left: indent, top: 1, bottom: 1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 22, child: marker),
            Expanded(child: content),
          ],
        ),
      );
}
