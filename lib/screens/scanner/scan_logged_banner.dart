import 'package:speleoloc/material.dart';

/// Confirms over the camera that a point went into the trip, naming the
/// place and its number, so the caver can move on to the next label
/// without leaving the scanner. A check mark carries the meaning as well as
/// the colour does.
class ScanLoggedBanner extends StatelessWidget {
  const ScanLoggedBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('scan_logged_banner'),
      color: Colors.green.shade700,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle, color: Colors.white, size: 28),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                message,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
