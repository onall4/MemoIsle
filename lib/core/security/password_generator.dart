import 'dart:math';

/// 密码生成选项。
class GeneratorOptions {
  const GeneratorOptions({
    this.length = 20,
    this.lowercase = true,
    this.uppercase = true,
    this.digits = true,
    this.symbols = true,
    this.excludeAmbiguous = true,
  });

  final int length;
  final bool lowercase;
  final bool uppercase;
  final bool digits;
  final bool symbols;

  /// 排除 0/O、1/l/I 等容易看错的字符。
  final bool excludeAmbiguous;

  GeneratorOptions copyWith({
    int? length,
    bool? lowercase,
    bool? uppercase,
    bool? digits,
    bool? symbols,
    bool? excludeAmbiguous,
  }) =>
      GeneratorOptions(
        length: length ?? this.length,
        lowercase: lowercase ?? this.lowercase,
        uppercase: uppercase ?? this.uppercase,
        digits: digits ?? this.digits,
        symbols: symbols ?? this.symbols,
        excludeAmbiguous: excludeAmbiguous ?? this.excludeAmbiguous,
      );
}

/// 用 `Random.secure()` 生成密码，并保证每个勾选的字符类别至少出现一次。
abstract final class PasswordGenerator {
  static const _lower = 'abcdefghijklmnopqrstuvwxyz';
  static const _upper = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  static const _digits = '0123456789';
  static const _symbols = r'!@#$%^&*()-_=+[]{};:,.?/~';
  static const _ambiguous = 'O0oIl1|`\'"';

  static final Random _rng = Random.secure();

  static List<String> _classes(GeneratorOptions o) {
    String filter(String s) =>
        o.excludeAmbiguous ? s.split('').where((c) => !_ambiguous.contains(c)).join() : s;
    return [
      if (o.lowercase) filter(_lower),
      if (o.uppercase) filter(_upper),
      if (o.digits) filter(_digits),
      if (o.symbols) filter(_symbols),
    ];
  }

  static String generate(GeneratorOptions o) {
    var classes = _classes(o);
    if (classes.isEmpty) classes = _classes(const GeneratorOptions());
    final length = max(o.length, classes.length);
    final pool = classes.join();
    final chars = <String>[
      for (final c in classes) c[_rng.nextInt(c.length)],
      for (var i = classes.length; i < length; i++) pool[_rng.nextInt(pool.length)],
    ];
    // Fisher–Yates 洗牌，避免"必选字符"总在开头。
    for (var i = chars.length - 1; i > 0; i--) {
      final j = _rng.nextInt(i + 1);
      final t = chars[i];
      chars[i] = chars[j];
      chars[j] = t;
    }
    return chars.join();
  }

  /// 估算生成结果的熵（bit）。
  static double entropyBits(GeneratorOptions o) {
    final pool = _classes(o).join().length;
    if (pool == 0) return 0;
    return o.length * log(pool) / ln2;
  }

  /// 易记的口令短语：由拼音音节组成的"词"，用连字符分隔，附一个数字。
  static String passphrase({int words = 5}) {
    const initials = ['b', 'p', 'm', 'f', 'd', 't', 'n', 'l', 'g', 'k', 'h', 'j', 'q', 'x', 'zh',
      'ch', 'sh', 'r', 'z', 'c', 's', 'y', 'w'];
    const finals = ['a', 'o', 'e', 'ai', 'ei', 'ao', 'ou', 'an', 'en', 'ang', 'eng', 'ong', 'i',
      'u', 'ia', 'ie', 'iu', 'in', 'ing', 'ua', 'uo', 'ui', 'un'];
    // 让音节看起来像真正的拼音：j/q/x 只接 i、u 开头的韵母，其余声母不接 i 开头的复韵母。
    String syllable() {
      final i = initials[_rng.nextInt(initials.length)];
      final allowed = switch (i) {
        'j' || 'q' || 'x' => finals.where((f) => f.startsWith('i') || f == 'u' || f == 'un').toList(),
        'b' || 'p' || 'm' || 'd' || 't' || 'n' || 'l' => finals,
        _ => finals.where((f) => !f.startsWith('i') || f == 'i').toList(),
      };
      return i + allowed[_rng.nextInt(allowed.length)];
    }
    final parts = <String>[];
    for (var i = 0; i < words; i++) {
      var w = syllable() + syllable();
      if (i == 0) w = w[0].toUpperCase() + w.substring(1);
      parts.add(w);
    }
    parts.add('${_rng.nextInt(90) + 10}');
    return parts.join('-');
  }
}
