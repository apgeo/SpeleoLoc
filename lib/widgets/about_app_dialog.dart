import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:url_launcher/url_launcher.dart';

/// The About dialog: who makes the app, where its source lives, and the
/// licences of everything it is built from (the packages' licences require
/// that they can be read by whoever receives the app).
Future<void> showAboutAppDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: Text(LocServ.inst.t('about')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('A project by '),
            GestureDetector(
              onTap: () => launchUrl(
                Uri.parse('https://speosilex.ro'),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text(
                'SpeoSilex',
                style: TextStyle(
                  color: Colors.blue,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: () => launchUrl(
            Uri.parse('https://github.com/apgeo/SpeleoLoc'),
            mode: LaunchMode.externalApplication,
          ),
          child: const Text(
            'SpeoLoc on GitHub',
            style: TextStyle(
              color: Colors.blue,
              decoration: TextDecoration.underline,
            ),
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () =>
            showLicensePage(context: ctx, applicationName: 'SpeleoLoc'),
        child: Text(LocServ.inst.t('about_licences')),
      ),
      TextButton(
        onPressed: () => Navigator.of(ctx).pop(),
        child: const Text('OK'),
      ),
    ],
  ),
);
