import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 与原生层通信的隐私功能：
/// * Android：FLAG_SECURE（禁止截屏、在最近任务中显示空白），复制时标记为敏感内容；
/// * iOS：复制时设置"仅本机"（不经通用剪贴板同步到其他设备）与过期时间。
abstract final class PrivacyChannel {
  static const _channel = MethodChannel('memoisle/privacy');
  static Timer? _clearTimer;

  static bool get _supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<void> setSecureScreen(bool enabled) async {
    if (!_supported || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('setSecure', {'enabled': enabled});
    } on PlatformException catch (e) {
      debugPrint('setSecure failed: $e');
    } on MissingPluginException {
      // 测试环境
    }
  }

  /// 复制敏感文本，并在 [clearAfter] 后清除剪贴板（若内容仍是我们复制的）。
  static Future<void> copySensitive(String text, {Duration clearAfter = const Duration(seconds: 45)}) async {
    var handled = false;
    if (_supported) {
      try {
        handled = await _channel.invokeMethod<bool>('copySensitive', {
              'text': text,
              'expireSeconds': clearAfter.inSeconds,
            }) ??
            false;
      } on PlatformException catch (e) {
        debugPrint('copySensitive failed: $e');
      } on MissingPluginException {
        handled = false;
      }
    }
    if (!handled) {
      await Clipboard.setData(ClipboardData(text: text));
    }
    _clearTimer?.cancel();
    if (clearAfter > Duration.zero) {
      _clearTimer = Timer(clearAfter, () => clearIfEquals(text));
    }
  }

  /// 普通复制（非敏感），不设置自动清除。
  static Future<void> copy(String text) => Clipboard.setData(ClipboardData(text: text));

  static Future<void> clearIfEquals(String text) async {
    if (_supported && Platform.isAndroid) {
      try {
        await _channel.invokeMethod('clearClipboard', {'ifEquals': text});
        return;
      } on PlatformException catch (e) {
        debugPrint('clearClipboard failed: $e');
      } on MissingPluginException {
        // 回退
      }
    }
    try {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      if (current?.text == text) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    } catch (_) {
      // 读取剪贴板失败（例如在后台），忽略。
    }
  }
}
