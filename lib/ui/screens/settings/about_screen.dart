import 'package:flutter/material.dart';

import '../../widgets/common.dart';
import '../../widgets/island_logo.dart';

/// 数据如何存放与加密。写给想知道细节的人，只陈述事实。
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const _sections = <(String, List<(String, String)>)>[
    ('数据存放', [
      ('只在本机', '没有账号和服务器。Android 正式版不申请网络权限，应用里没有统计或广告代码。'),
      ('不进系统备份', '已关闭 Android 云备份与设备迁移。数据只能通过"导出加密备份"带走。'),
    ]),
    ('加密', [
      ('主密码', '经 Argon2id（64 MiB 内存、3 轮）派生出密钥，用来解开随机生成的 256 位数据密钥。'),
      ('恢复码', '另一把能解开同一数据密钥的钥匙。修改主密码时数据不需要重新加密。'),
      ('数据库', 'SQLite3 Multiple Ciphers 整库加密（ChaCha20-Poly1305），搜索索引也在其中；密码等隐藏字段不进索引。'),
      ('照片', '每张单独用 XChaCha20-Poly1305 加密。相册选择器留下的明文副本会立即删除。'),
      ('备份文件', '分块认证加密，能发现篡改、截断和拼接。'),
      ('生物识别', '数据密钥存放在 iOS 钥匙串 / Android Keystore，通过系统生物识别才能取出。'),
    ]),
    ('使用时', [
      ('自动锁定', '离开应用或闲置一段时间后锁定；多任务界面不显示内容；Android 上可禁止截屏。'),
      ('剪贴板', '复制的密码会被标记为敏感内容，并在设定时间后清除；iOS 上不会同步到其他设备。'),
      ('输入法', '所有输入框都要求输入法不学习、不记录输入内容。'),
      ('输错密码', '连续输错 5 次后，每次需要等待更长时间。'),
    ]),
    ('注意', [
      ('没有后门', '主密码和恢复码都丢失时，数据无法找回。'),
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
