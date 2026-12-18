import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// Confirmation shown on a place that has just been created: the page stays
/// open so a photo or a voice note can be attached at once, without going
/// back to the list and finding the new row.
///
/// The buttons are 48 dp high so they can be hit with gloves on.
class CavePlaceSavedActions extends StatelessWidget {
  const CavePlaceSavedActions({
    super.key,
    required this.onTakePhoto,
    required this.onRecordAudio,
    required this.onDone,
  });

  final VoidCallback onTakePhoto;
  final VoidCallback onRecordAudio;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const minimumSize = Size(0, 48);
    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle, color: scheme.onSecondaryContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    LocServ.inst.t('cave_place_saved'),
                    style: TextStyle(
                      fontSize: 16,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: minimumSize),
                  onPressed: onTakePhoto,
                  icon: const Icon(Icons.camera_alt),
                  label: Text(LocServ.inst.t('new_photo')),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: minimumSize),
                  onPressed: onRecordAudio,
                  icon: const Icon(Icons.mic),
                  label: Text(LocServ.inst.t('new_audio_recording')),
                ),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: minimumSize),
                  onPressed: onDone,
                  child: Text(LocServ.inst.t('done')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
