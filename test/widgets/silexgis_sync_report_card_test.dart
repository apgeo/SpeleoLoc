import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/widgets/silexgis_sync_report_card.dart';

import '../support/layout_harness.dart';

/// Places put on a model here that went with it before they were sent are
/// told to the caver, who puts them on the model that replaced it.
void main() {
  useLayoutHarness();

  SilexgisSyncProgress after(int dropped) => SilexgisSyncProgress(
    phase: SilexgisSyncPhase.completed,
    surveyModels: SilexgisSurveyModelsApplied(
      modelsRemoved: 1,
      unsentMappingsDropped: dropped,
    ),
  );

  Future<void> pump(WidgetTester tester, SilexgisSyncProgress progress) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SilexgisSyncReportCard(progress: progress)),
        ),
      );

  testWidgets('places that went with their model are counted', (tester) async {
    final progress = after(3);
    await pump(tester, progress);

    expect(progress.needsAttention, isTrue);
    expect(
      find.text('3 places put on a 3D model were removed with it'),
      findsOneWidget,
    );
    expect(find.textContaining('model that replaced it'), findsOneWidget);
  });

  testWidgets('a model that took none of them asks for nothing', (
    tester,
  ) async {
    final progress = after(0);
    await pump(tester, progress);

    expect(progress.needsAttention, isFalse);
    expect(find.textContaining('3D model'), findsNothing);
  });
}
