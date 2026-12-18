import 'package:intl/intl.dart';

/// 日期工具。条目的"归属日"统一用 `yyyy-MM-dd` 文本表示。
abstract final class Dates {
  static String dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static DateTime parseDay(String key) => DateTime.parse(key);

  static String today() => dayKey(DateTime.now());

  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  static String weekday(DateTime d) => '周${_weekdays[d.weekday - 1]}';

  /// 列表中的友好日期：今天 / 昨天 / 12月3日 / 2023年12月3日。
  static String friendlyDay(DateTime d, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final day = dateOnly(d);
    final today = dateOnly(n);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    if (diff == 2) return '前天';
    if (diff == -1) return '明天';
    if (d.year == n.year) return '${d.month}月${d.day}日';
    return '${d.year}年${d.month}月${d.day}日';
  }

  /// 列表右侧的简短时间：今天 14:05 / 昨天 / 3月2日 / 2024/3/2。
  static String short(DateTime d, {DateTime? now}) {
    final l = d.toLocal();
    final n = now ?? DateTime.now();
    final diff = dateOnly(n).difference(dateOnly(l)).inDays;
    if (diff == 0) return time(l);
    if (diff == 1) return '昨天';
    if (l.year == n.year) return '${l.month}月${l.day}日';
    return '${l.year}/${l.month}/${l.day}';
  }

  static String fullDay(DateTime d) => '${d.year}年${d.month}月${d.day}日 ${weekday(d)}';

  static String time(DateTime d) => DateFormat('HH:mm').format(d.toLocal());

  static String dateTime(DateTime d) {
    final l = d.toLocal();
    return '${friendlyDay(l)} ${time(l)}';
  }

  /// "3 天前"之类的相对时间。
  static String relative(DateTime d, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final diff = n.difference(d.toLocal());
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    if (diff.inDays < 365) return '${diff.inDays ~/ 30} 个月前';
    return '${diff.inDays ~/ 365} 年前';
  }
}
