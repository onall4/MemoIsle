import 'package:flutter/material.dart';

/// 行内 Markdown 标记的识别结果。
enum InlineKind { bold, italic, strike, code, link }

class InlineToken {
  const InlineToken(this.kind, this.start, this.end, this.contentStart, this.contentEnd);

  final InlineKind kind;

  /// 整个标记（含符号）在行内的范围。
  final int start;
  final int end;

  /// 内容（不含符号）的范围。
  final int contentStart;
  final int contentEnd;
}

/// 行内解析：粗体、斜体、删除线、行内代码、链接。不处理嵌套，足够日常记录使用。
abstract final class MdInline {
  static final _pattern = RegExp(
    r'(\*\*(?=\S)(.+?)(?<=\S)\*\*)'
    r'|(__(?=\S)(.+?)(?<=\S)__)'
    r'|(~~(?=\S)(.+?)(?<=\S)~~)'
    r'|(`([^`\n]+)`)'
    r'|(\[([^\]\n]+)\]\(([^)\s]+)\))'
    r'|((?<![\*\w])\*(?=[^\s\*])([^\*\n]+?)(?<=\S)\*(?![\*\w]))'
    r'|((?<![_\w])_(?=[^\s_])([^_\n]+?)(?<=\S)_(?![_\w]))',
  );

  static List<InlineToken> parse(String s) {
    final out = <InlineToken>[];
    for (final m in _pattern.allMatches(s)) {
      if (m[1] != null) {
        out.add(InlineToken(InlineKind.bold, m.start, m.end, m.start + 2, m.end - 2));
      } else if (m[3] != null) {
        out.add(InlineToken(InlineKind.bold, m.start, m.end, m.start + 2, m.end - 2));
      } else if (m[5] != null) {
        out.add(InlineToken(InlineKind.strike, m.start, m.end, m.start + 2, m.end - 2));
      } else if (m[7] != null) {
        out.add(InlineToken(InlineKind.code, m.start, m.end, m.start + 1, m.end - 1));
      } else if (m[9] != null) {
        final textEnd = m.start + 1 + m[10]!.length;
        out.add(InlineToken(InlineKind.link, m.start, m.end, m.start + 1, textEnd));
      } else if (m[12] != null || m[14] != null) {
        out.add(InlineToken(InlineKind.italic, m.start, m.end, m.start + 1, m.end - 1));
      }
    }
    return out;
  }

  static TextStyle styleFor(InlineKind k, TextStyle base, ColorScheme cs) => switch (k) {
        InlineKind.bold => base.copyWith(fontWeight: FontWeight.w700),
        InlineKind.italic => base.copyWith(fontStyle: FontStyle.italic),
        InlineKind.strike => base.copyWith(decoration: TextDecoration.lineThrough, color: cs.onSurfaceVariant),
        InlineKind.code => base.copyWith(
            fontFamily: 'monospace',
            fontSize: (base.fontSize ?? 16) * 0.92,
            backgroundColor: cs.surfaceContainerHigh,
          ),
        InlineKind.link => base.copyWith(color: cs.primary, decoration: TextDecoration.underline),
      };

  /// 阅读模式：隐藏标记符号，只保留带样式的内容。
  static List<InlineSpan> render(String s, TextStyle base, ColorScheme cs) {
    final spans = <InlineSpan>[];
    var i = 0;
    for (final t in parse(s)) {
      if (t.start > i) spans.add(TextSpan(text: s.substring(i, t.start)));
      spans.add(TextSpan(text: s.substring(t.contentStart, t.contentEnd), style: styleFor(t.kind, base, cs)));
      i = t.end;
    }
    if (i < s.length) spans.add(TextSpan(text: s.substring(i)));
    return spans;
  }
}
