import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// Says, above the preview, that the photo shown was taken just before
/// Android closed the app, and where saving it will put it.
class RecoveredPhotoNote extends StatelessWidget {
  const RecoveredPhotoNote({super.key, required this.contextLost});

  /// Where the photo was meant to go is no longer known.
  final bool contextLost;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(Icons.restore, color: scheme.onSecondaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                LocServ.inst.t(
                  contextLost
                      ? 'camera_photo_recovered_unlinked'
                      : 'camera_photo_recovered',
                ),
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
