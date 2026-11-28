import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/screens/documents/document_format_registry.dart';

/// The editors, viewers and thumbnails each document format opens with.
final documentFormatRegistryProvider = Provider<DocumentFormatRegistry>((ref) {
  final registry = DocumentFormatRegistry();
  registerBuiltInDocumentFormats(registry);
  return registry;
});
