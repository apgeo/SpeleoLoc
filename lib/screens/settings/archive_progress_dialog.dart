import 'package:speleoloc/material.dart';

/// Shows what an archive export or import is doing while it runs.
///
/// Back does not close it: the page that opened it pops it when the work
/// ends, and with the dialog already gone that pop would close the page
/// instead.
class ArchiveProgressDialog extends StatefulWidget {
  const ArchiveProgressDialog({super.key});

  @override
  ArchiveProgressDialogState createState() => ArchiveProgressDialogState();
}

class ArchiveProgressDialogState extends State<ArchiveProgressDialog> {
  String _message = '';

  void updateMessage(String message) {
    if (mounted) setState(() => _message = message);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(_message),
          ],
        ),
      ),
    );
  }
}
