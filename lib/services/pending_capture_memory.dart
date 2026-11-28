import 'dart:convert';

import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';

/// Where a photo being taken on the camera screen is meant to go.
class PendingCapture {
  const PendingCapture({
    this.caveUuid,
    this.cavePlaceUuid,
    this.caveAreaUuid,
    this.contextLost = false,
  });

  final Uuid? caveUuid;
  final Uuid? cavePlaceUuid;
  final Uuid? caveAreaUuid;

  /// The marker no longer says where the photo was meant to go, so it is
  /// saved unlinked.
  final bool contextLost;
}

/// Remembers, while the camera app is in front, which cave, place or area
/// the camera screen was opened for.
///
/// Android may stop this app while another app (the camera) is in front.
/// The photo then comes back on the next start, through the picker's lost
/// data, but the screen that asked for it and everything it knew are gone.
/// The marker is what tells that photo apart from one another screen asked
/// for, and where it should be saved.
///
/// Kept on this device only: it says nothing another device should receive.
class PendingCaptureMemory {
  PendingCaptureMemory(this._config);

  static const String configKey = 'camera_capture_pending';

  final IConfigurationRepository _config;

  Future<void> remember(PendingCapture capture) =>
      _config.writeJson(configKey, {
        'cave': ?capture.caveUuid?.toString(),
        'cave_place': ?capture.cavePlaceUuid?.toString(),
        'cave_area': ?capture.caveAreaUuid?.toString(),
      });

  /// The capture in progress when the app was stopped, or null when the
  /// camera screen was not waiting for a photo.
  ///
  /// A marker that no longer reads back stands for an unlinked photo whose
  /// [PendingCapture.contextLost] is set: the photo itself is worth more
  /// than knowing where it was meant to go.
  Future<PendingCapture?> read() async {
    final raw = await _config.readString(configKey);
    if (raw == null) return null;
    const lost = PendingCapture(contextLost: true);
    final Object? json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      return lost;
    }
    if (json is! Map) return lost;
    final Map<Object?, Object?> fields = json;
    var unreadable = false;
    Uuid? id(String key) {
      final value = fields[key];
      if (value == null) return null;
      final parsed = value is String ? Uuid.tryParse(value) : null;
      if (parsed == null) unreadable = true;
      return parsed;
    }

    final capture = PendingCapture(
      caveUuid: id('cave'),
      cavePlaceUuid: id('cave_place'),
      caveAreaUuid: id('cave_area'),
    );
    final linked = [
      capture.caveUuid,
      capture.cavePlaceUuid,
      capture.caveAreaUuid,
    ].nonNulls.length;
    return unreadable || linked > 1 ? lost : capture;
  }

  Future<void> clear() => _config.delete(configKey);
}
