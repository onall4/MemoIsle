/// 符合 RFC 4180 的最小 CSV 解析/生成器（支持引号、转义引号、字段内换行、BOM）。
abstract final class Csv {
  static List<List<String>> parse(String input) {
    var text = input;
    if (text.startsWith('﻿')) text = text.substring(1);
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var inQuotes = false;
    var i = 0;
    // 自动识别分隔符：首行逗号少于分号/制表符时切换。
    final firstLine = text.split('\n').first;
    var sep = ',';
    if (';'.allMatches(firstLine).length > ','.allMatches(firstLine).length) sep = ';';
    if ('\t'.allMatches(firstLine).length > ','.allMatches(firstLine).length) sep = '\t';

    void endField() {
      row.add(field.toString());
      field.clear();
    }

    void endRow() {
      endField();
      if (!(row.length == 1 && row.first.isEmpty)) rows.add(row);
      row = <String>[];
    }

    while (i < text.length) {
      final c = text[i];
      if (inQuotes) {
        if (c == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          field.write(c);
        }
      } else if (c == '"') {
        inQuotes = true;
      } else if (c == sep) {
        endField();
      } else if (c == '\r') {
        // 忽略，交给 \n 处理
      } else if (c == '\n') {
        endRow();
      } else {
        field.write(c);
      }
      i++;
    }
    if (field.isNotEmpty || row.isNotEmpty) endRow();
    return rows;
  }

  static String encode(List<List<String>> rows) {
    String esc(String v) {
      if (v.contains(RegExp(r'[",\r\n]')) || v.startsWith(' ') || v.endsWith(' ')) {
        return '"${v.replaceAll('"', '""')}"';
      }
      return v;
    }

    return rows.map((r) => r.map(esc).join(',')).join('\r\n');
  }
}
