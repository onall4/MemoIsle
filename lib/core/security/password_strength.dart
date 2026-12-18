import 'dart:math';

/// 密码强度评估结果。
class StrengthResult {
  const StrengthResult({
    required this.score,
    required this.entropyBits,
    required this.warnings,
  });

  /// 0 很弱 · 1 弱 · 2 一般 · 3 强 · 4 很强
  final int score;
  final double entropyBits;
  final List<String> warnings;

  String get label => const ['很弱', '弱', '一般', '强', '很强'][score];
}

/// 轻量级的离线强度评估器（思路借鉴 zxcvbn）：
/// 字符集熵 × "有效长度"，并对常见密码、键盘序列、重复、日期等模式降权。
abstract final class PasswordStrength {
  static const _common = {
    '123456', '123456789', '12345678', '12345', '1234567', '1234567890', '111111', '000000',
    '123123', '654321', '666666', '888888', '112233', '121212', '520520', '5201314', '1314520',
    'password', 'passw0rd', 'password1', 'qwerty', 'qwerty123', 'qwertyuiop', 'abc123', 'abcd1234',
    'a123456', 'a12345678', 'aa123456', 'qq123456', 'woaini', 'woaini1314', 'woaini520', 'iloveyou',
    'admin', 'admin123', 'root', 'letmein', 'welcome', 'monkey', 'dragon', 'football', 'baseball',
    'sunshine', 'princess', 'master', 'shadow', 'superman', 'michael', 'qazwsx', '1qaz2wsx',
    'zxcvbnm', 'asdfghjkl', 'asd123', 'zxc123', 'qwe123', 'q1w2e3r4', '1q2w3e4r', 'test', 'test123',
    'guest', 'changeme', 'secret', 'hello', 'hello123', 'love', 'lovely', 'trustno1', 'starwars',
    'whatever', 'computer', 'internet', 'wangyang', 'zhangwei', 'liu123', 'li123456', 'wang123',
  };

  static const _sequences = [
    'abcdefghijklmnopqrstuvwxyz',
    '01234567890',
    'qwertyuiop',
    'asdfghjkl',
    'zxcvbnm',
    '1qaz2wsx3edc4rfv5tgb',
    'qazwsxedcrfvtgbyhnujm',
  ];

  static StrengthResult evaluate(String password) {
    if (password.isEmpty) {
      return const StrengthResult(score: 0, entropyBits: 0, warnings: ['请输入密码']);
    }
    final warnings = <String>[];
    final lower = password.toLowerCase();

    // 1. 常见密码（也去掉末尾数字和符号再比一次，如 "password2024!"）。
    final stripped = lower.replaceAll(RegExp(r'[\d!@#$%^&*.?_\-]+$'), '');
    if (_common.contains(lower) || (stripped.length >= 4 && _common.contains(stripped))) {
      return const StrengthResult(score: 0, entropyBits: 8, warnings: ['这是最常见的密码之一，几秒内就会被猜出']);
    }

    // 2. 字符集大小。
    var pool = 0;
    final hasLower = RegExp(r'[a-z]').hasMatch(password);
    final hasUpper = RegExp(r'[A-Z]').hasMatch(password);
    final hasDigit = RegExp(r'\d').hasMatch(password);
    final hasSymbol = RegExp(r'[^\w\s]|_').hasMatch(password.replaceAll(RegExp(r'[^\x00-\x7F]'), ''));
    final hasSpace = password.contains(' ');
    final hasOther = RegExp(r'[^\x00-\x7F]').hasMatch(password);
    if (hasLower) pool += 26;
    if (hasUpper) pool += 26;
    if (hasDigit) pool += 10;
    if (hasSymbol) pool += 33;
    if (hasSpace) pool += 1;
    if (hasOther) pool += 200; // 中文等非 ASCII 字符

    // 3. 有效长度：重复和连续字符只算一部分。
    final chars = password.runes.toList();
    var effective = 0.0;
    for (var i = 0; i < chars.length; i++) {
      if (i == 0) {
        effective += 1;
        continue;
      }
      final d = chars[i] - chars[i - 1];
      if (d == 0) {
        effective += 0.2;
      } else if (d.abs() == 1) {
        effective += 0.4;
      } else {
        effective += 1;
      }
    }

    // 4. 键盘或字母序列。
    var sequenceChars = 0;
    for (final seq in _sequences) {
      for (final s in [seq, seq.split('').reversed.join()]) {
        for (var len = s.length; len >= 4; len--) {
          var found = false;
          for (var start = 0; start + len <= s.length; start++) {
            if (lower.contains(s.substring(start, start + len))) {
              sequenceChars = max(sequenceChars, len);
              found = true;
              break;
            }
          }
          if (found) break;
        }
      }
    }
    if (sequenceChars >= 4) {
      effective -= sequenceChars * 0.6;
      warnings.add('包含键盘或字母序列（如 qwerty、abcd）');
    }

    // 5. 日期与纯数字。
    if (RegExp(r'(19|20)\d{2}[-./]?(0[1-9]|1[0-2])[-./]?(0[1-9]|[12]\d|3[01])').hasMatch(password)) {
      effective -= 4;
      warnings.add('包含日期，生日等信息容易被猜到');
    }
    if (RegExp(r'^\d+$').hasMatch(password)) {
      warnings.add('只有数字，建议混合字母和符号');
    }

    // 6. 不同字符太少。
    final unique = chars.toSet().length;
    if (unique <= 3 && chars.length > 4) {
      effective = min(effective, unique.toDouble() + 1);
      warnings.add('重复字符太多');
    }

    effective = max(effective, 1);
    final entropy = effective * (log(max(pool, 1)) / ln2);

    if (password.length < 8) warnings.add('长度少于 8 位');
    if (password.length < 12 && entropy < 60) warnings.add('建议至少 12 位，或使用随机生成的密码');
    if (!hasUpper && !hasSymbol && !hasOther && password.length < 16) {
      warnings.add('加入大写字母或符号会更强');
    }

    final score = switch (entropy) {
      < 28 => 0,
      < 40 => 1,
      < 60 => 2,
      < 80 => 3,
      _ => 4,
    };
    return StrengthResult(score: score, entropyBits: entropy, warnings: warnings);
  }
}
