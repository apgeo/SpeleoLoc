import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

class SQLCommandRunner extends ConsumerStatefulWidget {
  const SQLCommandRunner({super.key});

  @override
  ConsumerState<SQLCommandRunner> createState() => _SQLCommandRunnerState();
}

class _SQLCommandRunnerState extends ConsumerState<SQLCommandRunner>
    with AppBarMenuMixin<SQLCommandRunner>, ProductTourMixin<SQLCommandRunner> {
  @override
  String get tourId => 'sql_runner';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'input',
      titleLocKey: 'tour_sql_runner_input_title',
      bodyLocKey: 'tour_sql_runner_input_body',
    ),
    const TourStepDef(
      keyId: 'output',
      titleLocKey: 'tour_sql_runner_output_title',
      bodyLocKey: 'tour_sql_runner_output_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_sql_runner_menu_title',
      bodyLocKey: 'tour_sql_runner_menu_body',
    ),
  ];

  final TextEditingController _sqlController = TextEditingController();
  bool _isRunning = false;
  String _output = '';

  @override
  void dispose() {
    _sqlController.dispose();
    super.dispose();
  }

  Future<void> _runSql() async {
    final sql = _sqlController.text.trim();
    if (sql.isEmpty) {
      if (!mounted) return;
      SnackBarService.showWarning(LocServ.inst.t('sql_empty_command'));
      return;
    }

    setState(() {
      _isRunning = true;
      _output = '';
    });

    try {
      final normalized = sql.toLowerCase();
      final isQuery =
          normalized.startsWith('select') ||
          normalized.startsWith('pragma') ||
          normalized.startsWith('with') ||
          normalized.startsWith('explain');

      if (isQuery) {
        final rows = await ref.read(rawSqlRunnerProvider).select(sql);
        if (!mounted) return;

        if (rows.isEmpty) {
          setState(() {
            _output = LocServ.inst.t('sql_no_rows');
          });
          return;
        }

        final buffer = StringBuffer();
        for (final row in rows) {
          buffer.writeln(row.toString());
        }

        setState(() {
          _output = buffer.toString().trimRight();
        });
      } else {
        await ref.read(rawSqlRunnerProvider).execute(sql);
        if (!mounted) return;
        setState(() {
          _output = LocServ.inst.t('sql_success');
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _output = '${LocServ.inst.t('error')}: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isRunning = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('sql_command_runner')),
        actions: [
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            TextField(
              key: tourKeys['input'],
              controller: _sqlController,
              decoration: InputDecoration(
                labelText: LocServ.inst.t('sql_command'),
                hintText: LocServ.inst.t('sql_command_hint'),
                border: const OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
              keyboardType: TextInputType.multiline,
              // Twelve lines leave no room for the results below them on a
              // landscape phone; a short screen gets a short editor.
              minLines: MediaQuery.sizeOf(context).height < 600 ? 3 : 12,
              maxLines: MediaQuery.sizeOf(context).height < 600 ? 5 : 20,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                ElevatedButton.icon(
                  onPressed: _isRunning ? null : _runSql,
                  icon: const Icon(Icons.play_arrow),
                  label: Text(LocServ.inst.t('run_sql')),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              key: tourKeys['output'],
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade400),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: _isRunning
                    ? const Center(child: CircularProgressIndicator())
                    : SingleChildScrollView(
                        child: SelectableText(
                          _output.isEmpty
                              ? LocServ.inst.t('sql_output_placeholder')
                              : _output,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
