import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/geofeature_documents_page.dart';
import 'package:speleoloc/services/documents_controller.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

/// Page that lists documentation files.
///
/// When [cavePlaceUuid], [caveUuid], or [caveAreaUuid] is provided the page shows
/// documents for that specific geofeature.  When none is provided it shows
/// **all** documents from every cave (using [DocumentsSource.all]).
///
/// Internally this builds a [GeofeatureDocumentsPage] so all display logic
/// is shared.
class DocumentationFilesPage extends ConsumerStatefulWidget {
  const DocumentationFilesPage({
    super.key,
    this.cavePlaceUuid,
    this.caveUuid,
    this.caveAreaUuid,
  });

  final Uuid? cavePlaceUuid;
  final Uuid? caveUuid;
  final Uuid? caveAreaUuid;

  @override
  ConsumerState<DocumentationFilesPage> createState() =>
      _DocumentationFilesPageState();
}

class _DocumentationFilesPageState
    extends ConsumerState<DocumentationFilesPage> {
  static final _log = AppLogger.of('DocumentationFilesPage');

  DocumentsSource? _source;
  bool _isLoading = true;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_resolveSource());
  }

  Future<void> _resolveSource() async {
    if (_loadFailed) {
      setState(() {
        _loadFailed = false;
        _isLoading = true;
      });
    }
    try {
      _source = await _lookUpSource();
    } catch (e, st) {
      _log.warning('resolving the documents source failed', e, st);
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _isLoading = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<DocumentsSource> _lookUpSource() async {
    final cavePlaceUuid = widget.cavePlaceUuid;
    final caveUuid = widget.caveUuid;
    final caveAreaUuid = widget.caveAreaUuid;

    if (cavePlaceUuid != null) {
      final cp = await ref
          .read(cavePlaceRepositoryProvider)
          .findById(cavePlaceUuid);
      // The cave is shown as the parent of the place.
      final cave = cp == null
          ? null
          : await ref.read(caveRepositoryProvider).findById(cp.caveUuid);
      return DocumentsSource.cavePlace(
        cavePlaceUuid: cavePlaceUuid,
        cavePlaceTitle: cp?.title ?? '',
        caveTitle: cave?.title,
      );
    }
    if (caveUuid != null) {
      final cave = await ref.read(caveRepositoryProvider).findById(caveUuid);
      return DocumentsSource.cave(
        caveUuid: caveUuid,
        caveTitle: cave?.title ?? '',
      );
    }
    if (caveAreaUuid != null) {
      final area = await ref
          .read(caveRepositoryProvider)
          .findCaveAreaById(caveAreaUuid);
      return DocumentsSource.caveArea(
        caveAreaUuid: caveAreaUuid,
        caveAreaTitle: area?.title ?? '',
      );
    }
    // Show all documents from every cave.
    return DocumentsSource.all(
      geofeatureTitle: LocServ.inst.t('documentation_files'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    if (_isLoading || source == null) {
      return Scaffold(
        appBar: AppBar(title: Text(LocServ.inst.t('documentation_files'))),
        body: _loadFailed
            ? LoadErrorView(onRetry: () => unawaited(_resolveSource()))
            : const Center(child: CircularProgressIndicator()),
      );
    }

    return GeofeatureDocumentsPage(source: source);
  }
}
