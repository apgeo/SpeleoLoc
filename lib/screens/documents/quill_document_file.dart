import 'dart:convert';
import 'dart:io';

import 'package:flutter_quill/flutter_quill.dart';

/// Reads a rich-text document stored as Quill Delta JSON (`.qldoc`).
///
/// Throws when the file is missing or is not a Delta, so the caller can say
/// the document could not be read instead of showing it empty.
Future<Document> readQuillDocument(File file) async {
  final deltaJson = jsonDecode(await file.readAsString()) as List;
  return Document.fromJson(deltaJson);
}
