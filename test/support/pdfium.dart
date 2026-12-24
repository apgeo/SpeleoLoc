import 'dart:io';

import 'package:pdfrx/pdfrx.dart';

/// Points pdfrx at the PDFium library `flutter test` puts in the build
/// folder. On its own it looks where a built app or `dart test` keeps the
/// library, and finds neither here.
void usePdfiumFromBuild() {
  final platform = Platform.isMacOS ? 'macos' : 'linux';
  final file = Platform.isMacOS ? 'libpdfium.dylib' : 'libpdfium.so';
  Pdfrx.pdfiumModulePath = File(
    'build/native_assets/$platform/$file',
  ).absolute.path;
}
