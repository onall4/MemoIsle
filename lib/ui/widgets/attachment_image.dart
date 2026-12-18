import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/providers.dart';

/// 显示附件目录中的照片。
class AttachmentImage extends ConsumerWidget {
  const AttachmentImage({
    super.key,
    required this.uid,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.borderRadius,
  });

  final String uid;
  final BoxFit fit;

  /// 解码时缩放到的宽度（逻辑像素），列表缩略图用较小值以节省内存。
  final int? cacheWidth;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final image = Image.file(
      ref.watch(repoProvider).attachments.file(uid),
      fit: fit,
      gaplessPlayback: true,
      cacheWidth: cacheWidth == null ? null : (cacheWidth! * dpr).round(),
      frameBuilder: (context, child, frame, sync) => sync
          ? child
          : AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: const Duration(milliseconds: 220),
              child: child,
            ),
      errorBuilder: (_, _, _) => Container(
        color: cs.surfaceContainerHigh,
        alignment: Alignment.center,
        child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
      ),
    );
    return borderRadius == null ? image : ClipRRect(borderRadius: borderRadius!, child: image);
  }
}
