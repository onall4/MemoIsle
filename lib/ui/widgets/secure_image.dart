import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/session.dart';

/// 解密并显示加密存储的照片。解密在后台 isolate 中完成，结果有 LRU 缓存。
class SecureImage extends ConsumerStatefulWidget {
  const SecureImage({
    super.key,
    required this.uid,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.borderRadius,
  });

  final String uid;
  final BoxFit fit;

  /// 解码时缩放到的宽度（像素），列表缩略图用较小值以节省内存。
  final int? cacheWidth;
  final BorderRadius? borderRadius;

  @override
  ConsumerState<SecureImage> createState() => _SecureImageState();
}

class _SecureImageState extends ConsumerState<SecureImage> {
  Future<Uint8List>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SecureImage old) {
    super.didUpdateWidget(old);
    if (old.uid != widget.uid) _load();
  }

  void _load() => _future = ref.read(repoProvider).attachments.read(widget.uid);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final placeholder = Container(color: cs.surfaceContainerHigh);
    Widget child = FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) {
          return Container(
            color: cs.surfaceContainerHigh,
            alignment: Alignment.center,
            child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
          );
        }
        if (!snap.hasData) return placeholder;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        return Image.memory(
          snap.data!,
          fit: widget.fit,
          gaplessPlayback: true,
          cacheWidth: widget.cacheWidth == null ? null : (widget.cacheWidth! * dpr).round(),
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
      },
    );
    if (widget.borderRadius != null) {
      child = ClipRRect(borderRadius: widget.borderRadius!, child: child);
    }
    return child;
  }
}
