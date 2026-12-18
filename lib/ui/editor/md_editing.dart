import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'md_inline.dart';

final _heading = RegExp(r'^(#{1,6})(\s+)');
final _task = RegExp(r'^(\s*)([-*+])(\s+)\[([ xX])\](\s+)');
final _bullet = RegExp(r'^(\s*)([-*+])(\s+)');
final _ordered = RegExp(r'^(\s*)(\d+)([.)])(\s+)');
final _quote = RegExp(r'^(\s*>\s?)');
final _hr = RegExp(r'^\s*(---+|\*\*\*+|___+)\s*$');
final _fence = RegExp(r'^\s*```');

/// 一段文字范围及其样式。
class _Seg {
  _Seg(this.start, this.end, this.style);
  final int start;
  final int end;
  final TextStyle style;
}

/// 编辑时实时显示 Markdown 样式的控制器。
///
/// 只改样式、不增删字符：标题变大、粗体加粗、已完成的待办划掉、标记符号变淡。
/// 用户看到的就是保存下来的纯文本，任何时候都能用其他编辑器打开。
class MarkdownController extends TextEditingController {
  MarkdownController({super.text});

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final cs = Theme.of(context).colorScheme;
    final segs = _style(text, base, cs);

    // 输入法正在组字的部分加下划线（否则中文输入时看不到候选范围）。
    final composing = value.composing;
    final hasComposing = withComposing && value.isComposingRangeValid;
    final children = <TextSpan>[];
    for (final s in segs) {
      if (!hasComposing || s.end <= composing.start || s.start >= composing.end) {
        children.add(TextSpan(text: text.substring(s.start, s.end), style: s.style));
        continue;
      }
      final a = s.start < composing.start ? composing.start : s.start;
      final b = s.end > composing.end ? composing.end : s.end;
      if (a > s.start) children.add(TextSpan(text: text.substring(s.start, a), style: s.style));
      children.add(TextSpan(
        text: text.substring(a, b),
        style: s.style.copyWith(decoration: TextDecoration.underline),
      ));
      if (b < s.end) children.add(TextSpan(text: text.substring(b, s.end), style: s.style));
    }
    return TextSpan(style: base, children: children);
  }

  static List<_Seg> _style(String text, TextStyle base, ColorScheme cs) {
    final segs = <_Seg>[];
    final dim = base.copyWith(color: cs.onSurfaceVariant.withValues(alpha: 0.75));
    final mark = base.copyWith(color: cs.primary, fontWeight: FontWeight.w600);
    final mono = base.copyWith(fontFamily: 'monospace', fontSize: (base.fontSize ?? 16) * 0.92);
    var inFence = false;
    var offset = 0;

    void add(int s, int e, TextStyle st) {
      if (e > s) segs.add(_Seg(s, e, st));
    }

    void inline(int s, String line, TextStyle st) {
      var i = 0;
      for (final t in MdInline.parse(line)) {
        add(s + i, s + t.start, st);
        add(s + t.start, s + t.contentStart, dim);
        add(s + t.contentStart, s + t.contentEnd, MdInline.styleFor(t.kind, st, cs));
        add(s + t.contentEnd, s + t.end, dim);
        i = t.end;
      }
      add(s + i, s + line.length, st);
    }

    final lines = text.split('\n');
    for (var li = 0; li < lines.length; li++) {
      final line = lines[li];
      final s = offset;
      if (_fence.hasMatch(line)) {
        add(s, s + line.length, dim.copyWith(fontFamily: 'monospace'));
        inFence = !inFence;
      } else if (inFence) {
        add(s, s + line.length, mono);
      } else if (_hr.hasMatch(line)) {
        add(s, s + line.length, dim);
      } else if (_heading.firstMatch(line) case final m?) {
        final level = m[1]!.length;
        final scale = const [1.45, 1.3, 1.15, 1.05, 1.0, 1.0][level - 1];
        final h = base.copyWith(fontWeight: FontWeight.w700, fontSize: (base.fontSize ?? 16) * scale, height: 1.4);
        add(s, s + m.end, dim.copyWith(fontSize: h.fontSize));
        inline(s + m.end, line.substring(m.end), h);
      } else if (_task.firstMatch(line) case final m?) {
        final done = m[4] != ' ';
        add(s, s + m.end, mark);
        final rest = line.substring(m.end);
        inline(s + m.end, rest, done ? base.copyWith(decoration: TextDecoration.lineThrough, color: cs.onSurfaceVariant) : base);
      } else if (_bullet.firstMatch(line) case final m?) {
        add(s, s + m.end, mark);
        inline(s + m.end, line.substring(m.end), base);
      } else if (_ordered.firstMatch(line) case final m?) {
        add(s, s + m.end, mark);
        inline(s + m.end, line.substring(m.end), base);
      } else if (_quote.firstMatch(line) case final m?) {
        add(s, s + m.end, mark);
        inline(s + m.end, line.substring(m.end), base.copyWith(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic));
      } else {
        inline(s, line, base);
      }
      offset += line.length;
      if (li < lines.length - 1) {
        add(offset, offset + 1, base);
        offset += 1;
      }
    }
    return segs;
  }
}

/// 回车时自动续写列表 / 待办 / 编号 / 引用；在空的列表项上回车则结束列表。
class MarkdownListFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final sel = newValue.selection;
    if (!sel.isCollapsed || !oldValue.selection.isCollapsed) return newValue;
    if (newValue.text.length != oldValue.text.length + 1) return newValue;
    final caret = sel.baseOffset;
    if (caret <= 0 || newValue.text[caret - 1] != '\n') return newValue;
    // 确认只是在原光标处插入了一个换行
    if (oldValue.selection.baseOffset != caret - 1) return newValue;

    final text = newValue.text;
    final lineStart = caret - 2 < 0 ? 0 : text.lastIndexOf('\n', caret - 2) + 1;
    final line = text.substring(lineStart, caret - 1);

    String? prefix;
    int prefixLen = 0;
    if (_task.firstMatch(line) case final m?) {
      prefix = '${m[1]}${m[2]} [ ] ';
      prefixLen = m.end;
    } else if (_bullet.firstMatch(line) case final m?) {
      prefix = '${m[1]}${m[2]} ';
      prefixLen = m.end;
    } else if (_ordered.firstMatch(line) case final m?) {
      prefix = '${m[1]}${int.parse(m[2]!) + 1}${m[3]} ';
      prefixLen = m.end;
    } else if (_quote.firstMatch(line) case final m?) {
      prefix = m[1]!;
      prefixLen = m.end;
    }
    if (prefix == null) return newValue;

    if (line.substring(prefixLen).trim().isEmpty) {
      // 空项：去掉这一行的标记与刚输入的换行，结束列表。
      final t = text.substring(0, lineStart) + text.substring(caret);
      return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: lineStart));
    }
    final t = text.substring(0, caret) + prefix + text.substring(caret);
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: caret + prefix.length));
  }
}

/// 工具栏与快捷键执行的格式操作。全部是对纯文本的变换，可撤销。
abstract final class MdActions {
  /// 选中文字两侧加 / 去标记；没有选中时插入一对标记并把光标放在中间。
  static TextEditingValue wrap(TextEditingValue v, String marker) {
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final text = v.text;
    final s = sel.start;
    final e = sel.end;
    final m = marker.length;
    if (s >= m && e + m <= text.length && text.substring(s - m, s) == marker && text.substring(e, e + m) == marker) {
      final t = text.substring(0, s - m) + text.substring(s, e) + text.substring(e + m);
      return TextEditingValue(text: t, selection: TextSelection(baseOffset: s - m, extentOffset: e - m));
    }
    final t = text.substring(0, s) + marker + text.substring(s, e) + marker + text.substring(e);
    return TextEditingValue(
      text: t,
      selection: s == e ? TextSelection.collapsed(offset: s + m) : TextSelection(baseOffset: s + m, extentOffset: e + m),
    );
  }

  /// 选区所在的各行 [start, end)。
  static (int, int) _lineRange(String text, TextSelection sel) {
    final s = sel.isValid ? sel.start : text.length;
    final e = sel.isValid ? sel.end : text.length;
    final start = s == 0 ? 0 : text.lastIndexOf('\n', s - 1) + 1;
    final nl = text.indexOf('\n', e);
    return (start, nl < 0 ? text.length : nl);
  }

  static TextEditingValue _mapLines(TextEditingValue v, String Function(String line, int index) f) {
    final (start, end) = _lineRange(v.text, v.selection);
    final lines = v.text.substring(start, end).split('\n');
    final mapped = [for (var i = 0; i < lines.length; i++) f(lines[i], i)].join('\n');
    final t = v.text.substring(0, start) + mapped + v.text.substring(end);
    if (lines.length == 1) {
      // 单行：光标保持在相对行尾的同一位置，不跳到行首。
      final oldEnd = v.selection.isValid ? v.selection.end : end;
      final caret = (oldEnd + mapped.length - (end - start)).clamp(start, start + mapped.length);
      return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: caret));
    }
    return TextEditingValue(text: t, selection: TextSelection(baseOffset: start, extentOffset: start + mapped.length));
  }

  static String _stripListPrefix(String line) {
    for (final r in [_task, _bullet, _ordered, _quote]) {
      final m = r.firstMatch(line);
      if (m != null) {
        final indent = RegExp(r'^\s*').firstMatch(line)![0]!;
        return indent + line.substring(m.end);
      }
    }
    return line;
  }

  /// 选区内的非空行是否全都符合格式（全是空行时视为"否"，这样在空行上点按钮会插入格式）。
  static bool _allLines(TextEditingValue v, RegExp r) {
    final (start, end) = _lineRange(v.text, v.selection);
    final lines = v.text.substring(start, end).split('\n').where((l) => l.trim().isNotEmpty);
    return lines.isNotEmpty && lines.every(r.hasMatch);
  }

  static TextEditingValue bullet(TextEditingValue v) {
    final on = _allLines(v, _bullet) && !_allLines(v, _task);
    return _mapLines(v, (l, _) {
      if (on) return _stripListPrefix(l);
      final indent = RegExp(r'^\s*').firstMatch(l)![0]!;
      return '$indent- ${_stripListPrefix(l).trimLeft()}';
    });
  }

  static TextEditingValue numbered(TextEditingValue v) {
    final on = _allLines(v, _ordered);
    var n = 0;
    return _mapLines(v, (l, _) {
      if (on) return _stripListPrefix(l);
      n++;
      final indent = RegExp(r'^\s*').firstMatch(l)![0]!;
      return '$indent$n. ${_stripListPrefix(l).trimLeft()}';
    });
  }

  /// 不是待办的行变成待办；全部已是待办时，切换完成状态。
  static TextEditingValue task(TextEditingValue v) {
    if (_allLines(v, _task)) {
      return _mapLines(v, (l, _) => l.replaceFirstMapped(_task, (m) {
            final done = m[4] != ' ';
            return '${m[1]}${m[2]}${m[3]}[${done ? ' ' : 'x'}]${m[5]}';
          }));
    }
    return _mapLines(v, (l, _) {
      final indent = RegExp(r'^\s*').firstMatch(l)![0]!;
      return '$indent- [ ] ${_stripListPrefix(l).trimLeft()}';
    });
  }

  static TextEditingValue quote(TextEditingValue v) {
    final on = _allLines(v, _quote);
    return _mapLines(v, (l, _) => on ? l.replaceFirst(_quote, '') : '> $l');
  }

  /// 正文 → # → ## → ### → 正文
  static TextEditingValue heading(TextEditingValue v) => _mapLines(v, (l, _) {
        final m = _heading.firstMatch(l);
        final level = m == null ? 0 : m[1]!.length;
        final content = m == null ? l : l.substring(m.end);
        return level >= 3 ? content : '${'#' * (level + 1)} $content';
      });

  static TextEditingValue indent(TextEditingValue v) => _mapLines(v, (l, _) => '  $l');

  static TextEditingValue outdent(TextEditingValue v) =>
      _mapLines(v, (l, _) => l.startsWith('  ') ? l.substring(2) : l.replaceFirst(RegExp(r'^\s'), ''));

  /// 在光标处插入文字；如果需要独占一行（分割线），自动补换行。
  static TextEditingValue insert(TextEditingValue v, String s, {bool ownLine = false}) {
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    var ins = s;
    if (ownLine) {
      final before = v.text.substring(0, sel.start);
      final after = v.text.substring(sel.end);
      if (before.isNotEmpty && !before.endsWith('\n')) ins = '\n$ins';
      if (!after.startsWith('\n')) ins = '$ins\n';
    }
    final t = v.text.replaceRange(sel.start, sel.end, ins);
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: sel.start + ins.length));
  }

  static TextEditingValue codeBlock(TextEditingValue v) {
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    if (sel.isCollapsed) {
      final r = insert(v, '```\n\n```', ownLine: true);
      // 光标放进代码块中间那一行
      final pos = r.text.lastIndexOf('```', r.selection.baseOffset) - 1;
      return r.copyWith(selection: TextSelection.collapsed(offset: pos.clamp(0, r.text.length)));
    }
    return insert(v, '```\n${v.text.substring(sel.start, sel.end)}\n```', ownLine: true);
  }

  /// 切换第 [lineIndex] 行待办的完成状态（阅读模式中点击复选框）。
  static String toggleTaskAtLine(String text, int lineIndex) {
    final lines = text.split('\n');
    if (lineIndex < 0 || lineIndex >= lines.length) return text;
    lines[lineIndex] = lines[lineIndex].replaceFirstMapped(_task, (m) {
      final done = m[4] != ' ';
      return '${m[1]}${m[2]}${m[3]}[${done ? ' ' : 'x'}]${m[5]}';
    });
    return lines.join('\n');
  }
}
