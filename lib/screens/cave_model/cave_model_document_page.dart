import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';

/// A survey model opened from its document: shown with the cave it hangs on,
/// so its places can be mapped, once that cave is known.
class CaveModelDocumentPage extends ConsumerStatefulWidget {
  const CaveModelDocumentPage({
    super.key,
    required this.file,
    required this.doc,
  });

  final File file;
  final DocumentationFile doc;

  @override
  ConsumerState<CaveModelDocumentPage> createState() =>
      _CaveModelDocumentPageState();
}

class _CaveModelDocumentPageState extends ConsumerState<CaveModelDocumentPage> {
  // Asked once: a lookup begun in build would restart on every rebuild and
  // replace the viewer, WebView included, with the spinner each time.
  late final Future<Uuid?> _cave = ref
      .read(caveModelLocatorProvider)
      .caveOf(widget.doc);

  @override
  Widget build(BuildContext context) => FutureBuilder<Uuid?>(
    future: _cave,
    builder: (context, cave) => cave.connectionState != ConnectionState.done
        ? const Scaffold(
            backgroundColor: Colors.black,
            body: Center(child: CircularProgressIndicator()),
          )
        : CaveModelViewerPage(
            file: widget.file,
            title: widget.doc.title,
            model: widget.doc,
            caveUuid: cave.data,
          ),
  );
}
