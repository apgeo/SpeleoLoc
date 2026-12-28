import 'package:speleoloc/material.dart';
import 'package:intl/intl.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';
import 'package:speleoloc/utils/localization.dart';

/// The fields the phone's and the server's versions of an item disagree on,
/// each with both values, or why they cannot be shown.
class SilexgisVersionDifferences extends StatelessWidget {
  const SilexgisVersionDifferences({required this.comparison, super.key});

  final SilexgisVersionComparison comparison;

  @override
  Widget build(BuildContext context) {
    final comparison = this.comparison;
    return switch (comparison) {
      SilexgisNoServerCopy() => _Note(
        LocServ.inst.t('silexgis_compare_no_server_copy'),
      ),
      SilexgisNotCompared() => _Note(
        LocServ.inst.t('silexgis_compare_not_shown'),
      ),
      SilexgisVersionsCompared(:final differences) when differences.isEmpty =>
        _Note(LocServ.inst.t('silexgis_compare_same')),
      SilexgisVersionsCompared(:final differences) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            LocServ.inst.t('silexgis_compare_heading'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final difference in differences) _Difference(difference),
        ],
      ),
    };
  }
}

/// Shown when the comparison itself could not be made.
class SilexgisVersionDifferencesUnavailable extends StatelessWidget {
  const SilexgisVersionDifferencesUnavailable({super.key});

  @override
  Widget build(BuildContext context) =>
      _Note(LocServ.inst.t('silexgis_compare_not_shown'));
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: Theme.of(context).textTheme.bodySmall);
}

class _Difference extends StatelessWidget {
  const _Difference(this.difference);

  final SilexgisFieldDifference difference;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            LocServ.inst.t('silexgis_compare_field_${difference.field.name}'),
            style: theme.textTheme.labelLarge,
          ),
          _Side(
            LocServ.inst.t('silexgis_compare_phone'),
            silexgisFieldValueText(difference.phone),
          ),
          _Side(
            LocServ.inst.t('silexgis_compare_server'),
            silexgisFieldValueText(difference.server),
          ),
        ],
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: <InlineSpan>[
        TextSpan(
          text: '$label: ',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        TextSpan(text: value),
      ],
    ),
  );
}

/// One side's value as the caver reads it.
String silexgisFieldValueText(SilexgisFieldValue? value) => switch (value) {
  null => LocServ.inst.t('silexgis_compare_none'),
  SilexgisTextValue(:final text) => text,
  SilexgisMetresValue(:final metres) => '${_decimals(metres, 2)} m',
  SilexgisPositionValue(:final latitude, :final longitude) =>
    '${_decimals(latitude, 7)}, ${_decimals(longitude, 7)}',
  SilexgisMomentValue(:final epochMs) => DateFormat(
    'yyyy-MM-dd HH:mm:ss',
  ).format(DateTime.fromMillisecondsSinceEpoch(epochMs)),
  SilexgisReferenceValue(:final label) =>
    label ?? LocServ.inst.t('silexgis_compare_place_elsewhere'),
  SilexgisMapTypeValue(:final localName) => LocServ.inst.t(
    localName.replaceAll(' ', '_'),
  ),
  SilexgisCountValue(:final value) => '$value',
  SilexgisPixelValue(:final x, :final y) => '$x, $y',
};

/// [value] with at most [digits] decimals, without trailing zeros.
String _decimals(double value, int digits) {
  final fixed = value.toStringAsFixed(digits);
  if (!fixed.contains('.')) return fixed;
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}
