import 'package:image_picker/image_picker.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

/// Picks pictures and videos in Android's own photo picker, which shows the
/// library by date and needs no permission. Phones without one get the
/// system's file picker, limited to pictures and videos.
///
/// Left to itself the plugin opens a picker for files of any kind before
/// Android 16. This asks through a platform instance of its own, because
/// the switch is per instance and the app's other pickers keep the default.
class AndroidPhotoPicker extends ImagePicker {
  final _platform = ImagePickerAndroid()..useAndroidPhotoPicker = true;

  @override
  Future<List<XFile>> pickMultipleMedia({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) => _platform.getMedia(
    options: MediaOptions(
      allowMultiple: true,
      limit: limit,
      imageOptions: ImageOptions.createAndValidate(
        maxWidth: maxWidth,
        maxHeight: maxHeight,
        imageQuality: imageQuality,
        requestFullMetadata: requestFullMetadata,
      ),
    ),
  );
}
