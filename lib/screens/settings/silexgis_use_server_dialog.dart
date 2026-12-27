import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/settings/silexgis_version_differences.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';
import 'package:speleoloc/utils/localization.dart';

/// Asks before the caver's version of an item is given up for the server's,
/// and shows what that changes on the phone. Pops true when confirmed.
class SilexgisUseServerDialog extends StatelessWidget {
  const SilexgisUseServerDialog({required this.comparison, super.key});

  /// Started before the dialog opens, so that rebuilding it does not compare
  /// again.
  final Future<SilexgisVersionComparison> comparison;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(LocServ.inst.t('silexgis_review_use_server_title')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(LocServ.inst.t('silexgis_review_use_server_body')),
          const SizedBox(height: 12),
          FutureBuilder<SilexgisVersionComparison>(
            future: comparison,
            builder: (context, snapshot) {
              // A server row this build cannot read is no reason to keep the
              // caver from choosing; they are only told the differences
              // cannot be shown.
              if (snapshot.hasError) {
                return const SilexgisVersionDifferencesUnavailable();
              }
              final compared = snapshot.data;
              return compared == null
                  ? const LinearProgressIndicator()
                  : SilexgisVersionDifferences(comparison: compared);
            },
          ),
        ],
      ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(LocServ.inst.t('cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text(LocServ.inst.t('silexgis_review_use_server')),
      ),
    ],
  );
}
