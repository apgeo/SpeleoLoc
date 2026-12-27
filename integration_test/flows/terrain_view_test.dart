import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/terrain/terrain_message.dart';
import 'package:speleoloc/screens/terrain/terrain_view_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../support/cell.dart';
import '../support/flow.dart';
import '../support/invented_terrain_scene.dart';

/// A cave is drawn in ground kept on the phone, and the ground over it can be
/// asked to be cut away. This is what proves the page, the browser and the
/// graphics of the platform together; `terrain_screen_test.dart` goes through
/// the rest of the screen.
///
/// Writes a cave and a square of ground, so it runs against the invented
/// dataset only.
void main() {
  flow(
    'deep_terrain_view',
    (driver) async {
      final tester = driver.tester;
      String t(String key) => LocServ.inst.t(key);
      await driver.launch();
      final stored = await tester.runAsync(() async {
        await storeInventedGround(
          rootContainer,
          TerrainAreaPlan(inventedTerrainCell),
        );
        return storeInventedCave(rootContainer);
      });

      driver.push(TerrainViewPage(caveUuid: stored!.cave));
      await driver.pumpUntil(
        () {
          final failed = find.text(t('terrain_view_failed_title'));
          if (failed.evaluate().isNotEmpty) {
            final said = find.descendant(
              of: find.byType(TerrainMessage),
              matching: find.byType(Text),
            );
            fail(tester.widgetList<Text>(said).map((w) => w.data).join(' / '));
          }
          return find
                  .text(t('terrain_view_approximate'))
                  .evaluate()
                  .isNotEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty;
        },
        reason: 'the cave to be drawn in the ground',
        timeout: const Duration(minutes: 3),
      );
      expect(find.byType(WebViewWidget), findsOneWidget);
      await driver.shoot('50_terrain_see_through');

      await tester.tap(find.text(t('terrain_view_cut')));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text(t('terrain_view_failed_title')), findsNothing);
      await driver.shoot('51_terrain_cut_away');
      await driver.backToHome();
      expect(tester.takeException(), isNull);
    },
    needs: {Need.terrainView},
    inventedOnly: true,
    // Converting the ground takes a debug build about a minute.
    timeout: const Duration(minutes: 10),
  );
}
