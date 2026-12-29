import 'package:flutter/foundation.dart';
import 'package:speleoloc/services/map/map_point_undo.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Long enough to notice the message and reach the button with gloves on.
const _undoDuration = Duration(seconds: 8);

/// Says what just happened to the point of [place] and offers to take it
/// back. The page that made the edit may be gone when the button is pressed;
/// [onUndone] is for one that is still there to show the point again.
void showMapPointUndo({
  required String messageKey,
  required String place,
  required MapPointUndo undo,
  required VoidCallback onUndone,
}) {
  final loc = LocServ.inst;
  SnackBarService.showSuccess(
    loc.t(messageKey, {'place': place}),
    duration: _undoDuration,
    action: ToastAction(
      label: loc.t('undo'),
      onPressed: () async {
        final MapPointUndoResult result;
        try {
          result = await undo.run();
        } catch (e, st) {
          AppLogger.of(
            'MapPointUndo',
          ).warning('undoing a point edit failed', e, st);
          SnackBarService.showError(loc.t('map_point_undo_failed'));
          return;
        }
        switch (result) {
          case MapPointUndoResult.undone:
            SnackBarService.showInfo(
              loc.t('map_point_undone', {'place': place}),
            );
            onUndone();
          case MapPointUndoResult.changedSince:
            SnackBarService.showWarning(
              loc.t('map_point_undo_changed_since', {'place': place}),
            );
          case MapPointUndoResult.gone:
            SnackBarService.showWarning(
              loc.t('map_point_undo_gone', {'place': place}),
            );
        }
      },
    ),
  );
}
