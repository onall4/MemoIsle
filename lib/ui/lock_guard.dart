/// 打开系统选择器（相册、文件、分享面板）时应用会短暂进入后台，
/// 这期间不应触发自动锁定。用 [LockGuard.run] 包裹这类调用。
abstract final class LockGuard {
  static int _depth = 0;
  static DateTime? _releasedAt;

  static bool get suspended {
    if (_depth > 0) return true;
    // 选择器关闭后的短暂宽限期（resume 事件可能稍晚到达）。
    final r = _releasedAt;
    return r != null && DateTime.now().difference(r) < const Duration(seconds: 2);
  }

  static Future<T> run<T>(Future<T> Function() action) async {
    _depth++;
    try {
      return await action();
    } finally {
      _depth--;
      _releasedAt = DateTime.now();
    }
  }
}
