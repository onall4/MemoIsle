import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/util/temp_files.dart';
import '../../../data/db/database.dart';
import '../../../data/models/record_view.dart';
import '../../lock_guard.dart';
import '../../widgets/common.dart';
import '../../widgets/secure_image.dart';

/// 从相册或相机取照片。选择器留在缓存目录的明文副本会立即删除。
Future<List<AttachmentDraft>> pickPhotos(BuildContext context) async {
  final camera = await showModalBottomSheet<bool>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('从相册选择'),
            onTap: () => Navigator.pop(ctx, false),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('拍照'),
            onTap: () => Navigator.pop(ctx, true),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (camera == null) return const [];

  final picker = ImagePicker();
  final tempBefore = await TempFiles.snapshot();
  try {
    final files = await LockGuard.run(() async {
      if (camera) {
        final f = await picker.pickImage(source: ImageSource.camera, maxWidth: 2048, maxHeight: 2048, imageQuality: 85);
        return f == null ? <XFile>[] : [f];
      }
      return picker.pickMultiImage(maxWidth: 2048, maxHeight: 2048, imageQuality: 85, limit: 9);
    });
    final out = <AttachmentDraft>[];
    for (final f in files) {
      final bytes = await f.readAsBytes();
      final (w, h) = await _dimensions(bytes);
      out.add(AttachmentDraft.fresh(bytes: bytes, mime: _mime(bytes), width: w, height: h));
    }
    return out;
  } catch (e) {
    if (context.mounted) showSnack(context, '无法打开${camera ? '相机' : '相册'}：$e');
    return const [];
  } finally {
    await TempFiles.removeNewSince(tempBefore);
  }
}

String _mime(Uint8List b) {
  if (b.length > 3 && b[0] == 0x89 && b[1] == 0x50) return 'image/png';
  if (b.length > 3 && b[0] == 0x47 && b[1] == 0x49) return 'image/gif';
  if (b.length > 11 && b[8] == 0x57 && b[9] == 0x45) return 'image/webp';
  return 'image/jpeg';
}

Future<(int?, int?)> _dimensions(Uint8List bytes) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final desc = await ui.ImageDescriptor.encoded(buffer);
    final r = (desc.width, desc.height);
    desc.dispose();
    buffer.dispose();
    return r;
  } catch (_) {
    return (null, null);
  }
}

/// 编辑时的照片条：可删除。
class PhotoStrip extends StatelessWidget {
  const PhotoStrip({super.key, required this.attachments, required this.onRemove});
  final List<AttachmentDraft> attachments;
  final ValueChanged<AttachmentDraft> onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 84,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final a = attachments[i];
          return Stack(
            children: [
              SizedBox(
                width: 84,
                height: 84,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: a.bytes != null
                      ? Image.memory(a.bytes!, fit: BoxFit.cover, cacheWidth: 250)
                      : SecureImage(uid: a.existing!.uid, cacheWidth: 84),
                ),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: IconButton.filled(
                  tooltip: '移除',
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(26, 26),
                    padding: EdgeInsets.zero,
                  ),
                  iconSize: 16,
                  onPressed: () => onRemove(a),
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 阅读时的照片网格，点击全屏查看。
class PhotoGrid extends StatelessWidget {
  const PhotoGrid({super.key, required this.attachments});
  final List<AttachmentRow> attachments;

  @override
  Widget build(BuildContext context) {
    final n = attachments.length;
    final single = n == 1;
    final ratio = single && attachments.first.width != null && attachments.first.height != null
        ? (attachments.first.width! / attachments.first.height!).clamp(0.6, 2.0)
        : 1.0;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: n,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: single ? 1 : 3,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        childAspectRatio: ratio,
      ),
      itemBuilder: (context, i) => GestureDetector(
        onTap: () => Navigator.of(context).push(PageRouteBuilder(
          pageBuilder: (_, _, _) => PhotoViewer(attachments: attachments, initial: i),
          transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
        )),
        child: SecureImage(
          uid: attachments[i].uid,
          cacheWidth: single ? 600 : 200,
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    );
  }
}

/// 全屏照片浏览：左右滑动、双指缩放。
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.attachments, required this.initial});
  final List<AttachmentRow> attachments;
  final int initial;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text('${_index + 1} / ${widget.attachments.length}', style: const TextStyle(color: Colors.white)),
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: widget.attachments.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 5,
          child: Center(child: SecureImage(uid: widget.attachments[i].uid, fit: BoxFit.contain)),
        ),
      ),
    );
  }
}
