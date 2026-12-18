import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/cave_place_qr_generator.dart';
import 'package:speleoloc/utils/localization.dart';

/// Thumbnails of the QR images a batch produced, under a line that counts
/// them, so the image output can be checked before it is exported.
class GeneratedQrImageGrid extends StatelessWidget {
  final List<GeneratedFile> images;

  const GeneratedQrImageGrid({super.key, required this.images});

  @override
  Widget build(BuildContext context) {
    final count = images.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            LocServ.inst.plural('qr_images_generated', count, {
              'count': '$count',
            }),
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        Expanded(
          child: GridView.builder(
            // Leaves room for the export button floating over the last row.
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 88),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 160,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.8,
            ),
            itemCount: count,
            itemBuilder: (context, i) => _Thumbnail(file: images[i]),
          ),
        ),
      ],
    );
  }
}

class _Thumbnail extends StatelessWidget {
  final GeneratedFile file;

  const _Thumbnail({required this.file});

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: Image.memory(
              file.bytes,
              fit: BoxFit.contain,
              // Decode at thumbnail size: a batch can hold hundreds of
              // full-size codes.
              cacheWidth: 320,
              gaplessPlayback: true,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(4),
            child: Text(
              file.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
