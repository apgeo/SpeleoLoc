import 'dart:async';
import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/localization.dart';

/// Full-screen, swipeable image gallery for a list of image [DocumentationFile]s.
///
/// Opened when the user taps an image in the documents list: it shows the
/// tapped image and lets them swipe left/right through the other images in the
/// same (already filtered/sorted) list, each with pinch-to-zoom and pan. The
/// pictures are read-only here — editing stays on the list's long-press menu;
/// only the shown picture's title can be changed, when [onRename] is given.
class ImageGalleryViewerPage extends StatefulWidget {
  const ImageGalleryViewerPage({
    super.key,
    required this.images,
    required this.initialIndex,
    required this.docsDir,
    this.onRename,
  });

  /// Image documents to page through, in display order.
  final List<DocumentationFile> images;

  /// Index (into [images]) of the image to show first.
  final int initialIndex;

  /// Absolute path of the app documents directory; [DocumentationFile.fileName]
  /// is stored relative to it.
  final String docsDir;

  /// Renames the picture shown, resolving to its new title, or null when it
  /// kept its title. Without it the gallery offers no rename.
  final Future<String?> Function(BuildContext context, DocumentationFile doc)?
  onRename;

  @override
  State<ImageGalleryViewerPage> createState() => _ImageGalleryViewerPageState();
}

class _ImageGalleryViewerPageState extends State<ImageGalleryViewerPage> {
  late final PageController _controller;
  late int _index;
  // Its own copy, so a rename shows in the header without the caller
  // rebuilding the gallery.
  late final List<DocumentationFile> _images = List.of(widget.images);

  @override
  void initState() {
    super.initState();
    _index = widget.images.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.images.length - 1);
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  File _fileFor(DocumentationFile doc) =>
      File('${widget.docsDir}/${doc.fileName}');

  Future<void> _rename(
    Future<String?> Function(BuildContext, DocumentationFile) onRename,
  ) async {
    final index = _index;
    final title = await onRename(context, _images[index]);
    if (title == null || !mounted) return;
    setState(() => _images[index] = _images[index].copyWith(title: title));
  }

  @override
  Widget build(BuildContext context) {
    if (_images.isEmpty) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Icon(Icons.broken_image, color: Colors.white54, size: 64),
        ),
      );
    }
    final current = _images[_index];
    final onRename = widget.onRename;
    final title = current.title.isNotEmpty ? current.title : current.fileName;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(color: Colors.white, fontSize: 16),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '${_index + 1} / ${_images.length}',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
        actions: [
          if (onRename != null)
            IconButton(
              icon: const Icon(Icons.drive_file_rename_outline),
              tooltip: LocServ.inst.t('rename_document'),
              onPressed: () => unawaited(_rename(onRename)),
            ),
        ],
      ),
      body: PhotoViewGallery.builder(
        pageController: _controller,
        itemCount: _images.length,
        onPageChanged: (i) => setState(() => _index = i),
        backgroundDecoration: const BoxDecoration(color: Colors.black),
        loadingBuilder: (context, event) =>
            const Center(child: CircularProgressIndicator(color: Colors.white)),
        builder: (context, index) {
          final doc = _images[index];
          final file = _fileFor(doc);
          if (!file.existsSync()) {
            return PhotoViewGalleryPageOptions.customChild(
              child: const Center(
                child: Icon(
                  Icons.broken_image,
                  color: Colors.white54,
                  size: 64,
                ),
              ),
            );
          }
          return PhotoViewGalleryPageOptions(
            imageProvider: FileImage(file),
            minScale: PhotoViewComputedScale.contained * 0.8,
            maxScale: PhotoViewComputedScale.covered * 5.0,
            initialScale: PhotoViewComputedScale.contained,
          );
        },
      ),
    );
  }
}
