import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// The names of the protected caves a question is about, folded away until
/// someone wants to read them: a whole register can hold hundreds.
class ProtectedCaveNames extends StatelessWidget {
  const ProtectedCaveNames({super.key, required this.titles});

  final List<String> titles;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.only(bottom: 8),
    expandedCrossAxisAlignment: CrossAxisAlignment.start,
    expandedAlignment: Alignment.centerLeft,
    title: Text(LocServ.inst.t('protected_show_names')),
    children: [for (final title in titles) Text(title)],
  );
}
