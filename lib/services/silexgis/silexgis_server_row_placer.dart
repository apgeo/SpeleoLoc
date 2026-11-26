import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_row_handler.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_version_reread.dart';
import 'package:speleoloc/services/silexgis/silexgis_unreadable_server_row.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Puts the server's row of an item in place of the device's, whatever
/// section it belongs to.
///
/// The row is written now when the decision handed it over. When it did not —
/// that stream would not hand this account the row now — or it cannot be
/// written here, that section's stream alone is read again from the
/// beginning: the server's row did not change after the device's position, so
/// an incremental read would never bring it. The other streams keep their
/// positions. A row handed over in a shape this build cannot read is treated
/// as not handed over, so one bad row costs a fresh read of its section
/// rather than failing every read of the decisions around it.
class SilexgisServerRowPlacer {
  SilexgisServerRowPlacer({
    required SilexgisServerVersionReread reread,
    required List<SilexgisServerRowHandler> handlers,
  }) : _reread = reread,
       _handlers = <SyncUploadSection, SilexgisServerRowHandler>{
         for (final handler in handlers)
           for (final section in handler.sections) section: handler,
       };

  final SilexgisServerVersionReread _reread;
  final Map<SyncUploadSection, SilexgisServerRowHandler> _handlers;
  final _log = AppLogger.of('SilexgisServerRowPlacer');

  /// Returns true when the server's row is in place now; false when the next
  /// run of [setId] brings it.
  ///
  /// The local row must no longer be held back from what the server says —
  /// neither waiting for a reviewer nor edited since the two sides last
  /// agreed — or the write leaves it as the caver has it.
  Future<bool> place(
    String profileUuid,
    String? setId,
    SilexgisHeldItem held,
    Map<String, Object?>? current,
  ) async {
    final handler = _handlers[held.section];
    if (handler == null) return false;
    if (current != null && await _write(handler, profileUuid, held, current)) {
      return true;
    }
    await _reread.rereadFromBeginning(profileUuid, setId, handler.stream);
    return false;
  }

  Future<bool> _write(
    SilexgisServerRowHandler handler,
    String profileUuid,
    SilexgisHeldItem held,
    Map<String, Object?> current,
  ) async {
    try {
      return await handler.write(profileUuid, held, current);
    } on SilexgisUnreadableServerRow catch (e) {
      _log.warning(
        'the server row of ${held.entityTable} ${held.entityUuid} '
        'cannot be read; reading ${held.section.name} again instead: $e',
      );
      return false;
    }
  }
}
