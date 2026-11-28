import 'package:flutter/painting.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:speleoloc/utils/edited_image_output.dart';

/// Longest side, in pixels, the editor renders a result at.
///
/// The editor renders at the picture's own resolution up to this bound. The
/// package's default bound of 2000 px would hand back a reduced copy of a
/// 12 MP photo, and the save would replace the caver's original with it.
/// Beyond that default the package has no limit; the result is rendered on
/// the GPU, and
/// 8192 px is a texture size current phone GPUs render into; it is above the
/// long side of phone cameras' full-resolution photos.
const double editedImageMaxSide = 8192;

/// Quality of a JPEG result. Close to lossless, so one edit does not visibly
/// degrade a photo, without the size of quality 100.
const int editedImageJpegQuality = 95;

/// How the editor writes its result for a picture stored as [format].
ImageGenerationConfigs imageGenerationConfigsFor(EditedImageFormat format) =>
    ImageGenerationConfigs(
      outputFormat: switch (format) {
        EditedImageFormat.jpeg => OutputFormat.jpg,
        EditedImageFormat.png => OutputFormat.png,
      },
      jpegQuality: editedImageJpegQuality,
      maxOutputSize: const Size(editedImageMaxSide, editedImageMaxSide),
    );
