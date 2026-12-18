/// 轻量 Markdown 工具：生成列表预览用的纯文本。
abstract final class Md {
  static final _lineMarker = RegExp(r'^\s*(#{1,6}\s+|>\s?|[-*+]\s+\[[ xX]\]\s+|[-*+]\s+|\d+[.)]\s+)');
  static final _inline = RegExp(r'(\*\*|__|~~|`|\*|_)');
  static final _link = RegExp(r'\[([^\]]*)\]\([^)]*\)');

  /// 去掉行首标记（标题、列表、引用、待办）与行内标记，保留可读文字。
  static String plainLine(String line) {
    var s = line.replaceFirst(_lineMarker, '');
    s = s.replaceAllMapped(_link, (m) => m[1] ?? '');
    s = s.replaceAll(_inline, '');
    return s.trim();
  }

  /// 正文中非空、非分割线、非代码围栏的行，去掉标记后返回。
  static List<String> plainLines(String text) => [
        for (final l in text.split('\n'))
          if (!RegExp(r'^\s*(```|---+|\*\*\*+)\s*$').hasMatch(l))
            if (plainLine(l).isNotEmpty) plainLine(l),
      ];

  /// 待办统计：(已完成, 总数)。
  static (int, int) taskCount(String text) {
    var done = 0;
    var total = 0;
    for (final m in RegExp(r'^\s*[-*+]\s+\[([ xX])\]', multiLine: true).allMatches(text)) {
      total++;
      if (m[1] != ' ') done++;
    }
    return (done, total);
  }
}
