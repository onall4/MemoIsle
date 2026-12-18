import 'package:flutter/material.dart';

import '../../widgets/common.dart';
import '../../widgets/island_logo.dart';

/// 数据如何存放。只陈述事实。
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const _sections = <(String, List<(String, String)>)>[
    ('数据存放', [
      ('只在本机', '没有账号和服务器，应用里没有统计或广告代码。'),
      ('不加密', '记录、照片和备份文件都以普通格式保存，应用没有密码。'),
    ]),
    ('注意', [
      ('定期备份', '手机丢失或损坏，没有备份的数据就没了。'),
    ]),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const SizedBox(height: 16),
          const Center(child: IslandLogo(size: 56)),
          const SizedBox(height: 8),
          Text('MemoIsle 1.0.0', textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
          for (final (title, items) in _sections) ...[
            SectionHeader(title),
            for (final (k, v) in items)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(k, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(v, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
