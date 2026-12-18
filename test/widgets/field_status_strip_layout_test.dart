import 'package:speleoloc/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/field_status/detection_status_strip.dart';
import 'package:speleoloc/widgets/field_status/trip_status_strip.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

/// The strips are one line on every screen; a long count, a narrow phone or
/// a large font must cut the details, never overflow.
void main() {
  useLayoutHarness();

  testLaysOutEverywhere(
    'a recording strip with detection on',
    () => Scaffold(
      body: TripStatusStrip(
        paused: false,
        detectionOn: true,
        startedAt: DateTime(2026, 11, 17, 9),
        pointCount: 1234,
        clock: FakeClock(DateTime(2026, 11, 17, 21, 59)),
        onOpen: () {},
        onTogglePause: () {},
        onLogPoints: () {},
      ),
    ),
  );

  testLaysOutEverywhere(
    'a paused strip',
    () => Scaffold(
      body: TripStatusStrip(
        paused: true,
        detectionOn: false,
        pointCount: 7,
        onOpen: () {},
        onTogglePause: () {},
        onLogPoints: () {},
      ),
    ),
  );

  testLaysOutEverywhere(
    'the detection strip',
    () => Scaffold(body: DetectionStatusStrip(onOpen: () {})),
  );

  // Narrower than any profile above, with the largest font Android offers.
  const smallPhoneLargeText = DeviceProfile(
    name: 'phone_small_largest_text',
    size: Size(320, 568),
    devicePixelRatio: 2.0,
    textScale: 2.0,
  );

  TripStatusStrip recording() => TripStatusStrip(
    paused: false,
    detectionOn: true,
    startedAt: DateTime(2026, 11, 17, 9),
    pointCount: 1234,
    clock: FakeClock(DateTime(2026, 11, 17, 21, 59)),
    onOpen: () {},
    onTogglePause: () {},
    onLogPoints: () {},
  );

  testLaysOutEverywhere(
    'a recording strip on a small phone with the largest text',
    () => Scaffold(body: recording()),
    profiles: const [smallPhoneLargeText],
  );

  testWidgets('on a small phone with the largest text the details give way, '
      'the state word and both buttons stay whole', (tester) async {
    tester.view.physicalSize = smallPhoneLargeText.size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: 2,
          maxScaleFactor: 2,
          child: Scaffold(body: recording()),
        ),
      ),
    );

    for (final key in ['trip_status_log_points', 'trip_status_toggle_pause']) {
      final rect = tester.getRect(find.byKey(ValueKey(key)));
      expect(rect.width, greaterThanOrEqualTo(48), reason: key);
      expect(rect.height, greaterThanOrEqualTo(48), reason: key);
      expect(rect.right, lessThanOrEqualTo(320), reason: key);
    }
    final line = tester.renderObject<RenderParagraph>(
      find.textContaining('Recording', findRichText: true),
    );
    expect(line.didExceedMaxLines, isTrue, reason: 'the details are cut');
    final word = line.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 'Recording'.length),
    );
    expect(word, isNotEmpty);
    expect(word.last.right, lessThanOrEqualTo(line.size.width));
  });

  testWidgets('the detection strip is a 48 dp target that says what it opens', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true, fontFamily: 'Roboto'),
        home: Scaffold(body: DetectionStatusStrip(onOpen: () {})),
      ),
    );

    final strip = find.ancestor(
      of: find.text(LocServ.inst.t('detection_status_on')),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(strip).height, greaterThanOrEqualTo(48));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

    final node = tester.getSemantics(strip);
    expect(node.hint, LocServ.inst.t('detection_status_open_hint'));
    expect(node.label, contains(LocServ.inst.t('detection_status_on')));
    handle.dispose();
  });
}
