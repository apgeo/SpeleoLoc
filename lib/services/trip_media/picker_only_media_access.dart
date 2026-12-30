import 'package:image_picker/image_picker.dart';
import 'package:speleoloc/services/trip_media/picked_files_media_source.dart';
import 'package:speleoloc/services/trip_media/trip_media_access.dart';

/// The way in on Android, where the app holds no permission to read the
/// photo library: the caver picks the trip's pictures in the system picker,
/// and nothing is ever asked for.
class PickerOnlyMediaAccess extends TripMediaAccessResolver {
  const PickerOnlyMediaAccess(this._picker);

  final ImagePicker _picker;

  @override
  Future<TripMediaResolution> resolve() async => TripMediaResolution(
    TripMediaAccess.pickerOnly,
    PickedFilesMediaSource(picker: _picker, ownsFiles: true),
  );
}
