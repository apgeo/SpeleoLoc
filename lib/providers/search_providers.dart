import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/search/document_text_reader.dart';
import 'package:speleoloc/services/search/pdf_text_reader.dart';
import 'package:speleoloc/services/search/search_index.dart';
import 'package:speleoloc/services/search/search_record_source.dart';
import 'package:speleoloc/services/search/search_service.dart';
import 'package:speleoloc/utils/file_utils.dart';

/// Kept in the caches folder: the index can be built again from what the app
/// stores, so it belongs in no backup, and the system may clear it.
final searchIndexProvider = Provider<SearchIndex>((ref) {
  final index = SearchIndex.inFile(
    () async => File(
      p.join((await getApplicationCacheDirectory()).path, 'search_index.db'),
    ),
  );
  ref.onDispose(index.close);
  return index;
});

final searchServiceProvider = Provider<SearchService>(
  (ref) => SearchService(
    records: SearchRecordSource(ref.watch(appDatabaseProvider)),
    documents: ref.watch(documentationRepositoryProvider),
    index: ref.watch(searchIndexProvider),
    reader: const DocumentTextReader(readPdf: readPdfText),
    resolveFile: getDocumentsFile,
  ),
);
