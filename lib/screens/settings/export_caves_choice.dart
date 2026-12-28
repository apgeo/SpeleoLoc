import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/settings/cave_selection_page.dart';
import 'package:speleoloc/utils/localization.dart';

/// The choice between exporting the whole database and exporting some caves.
///
/// [chosen] is null for all caves; otherwise the caves picked so far, which
/// can be none yet.
class ExportCavesChoice extends StatelessWidget {
  const ExportCavesChoice({
    super.key,
    required this.chosen,
    required this.onChanged,
  });

  final List<Cave>? chosen;
  final ValueChanged<List<Cave>?> onChanged;

  Future<void> _pick(BuildContext context) async {
    final picked = await Navigator.push<List<Cave>>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            CaveSelectionPage(initial: {...?chosen?.map((c) => c.uuid)}),
      ),
    );
    if (picked != null && context.mounted) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final caves = chosen;
    return RadioGroup<bool>(
      groupValue: caves != null,
      onChanged: (selected) =>
          onChanged(selected ?? false ? const <Cave>[] : null),
      child: Column(
        children: [
          RadioListTile<bool>(
            title: Text(LocServ.inst.t('export_scope_all')),
            value: false,
          ),
          RadioListTile<bool>(
            title: Text(LocServ.inst.t('export_scope_selected')),
            subtitle: Text(LocServ.inst.t('export_scope_selected_desc')),
            value: true,
          ),
          if (caves != null)
            ListTile(
              leading: const Icon(Icons.checklist),
              title: Text(chosenCavesText(caves.length)),
              // Names, not only a count: they are what is about to be
              // handed to someone else.
              subtitle: Text(
                caves.isEmpty
                    ? LocServ.inst.t('export_choose_caves')
                    : caves.map((c) => c.title).join(', '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pick(context),
            ),
        ],
      ),
    );
  }
}
