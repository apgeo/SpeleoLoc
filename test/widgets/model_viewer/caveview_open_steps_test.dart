import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/widgets/model_viewer/caveview_web_view.dart';

/// Opening the viewer is a chain of platform calls ending in loading the
/// model's page. A screen closed partway through must not reach that last
/// step: the page would load the model and its WebGL memory again, after
/// the viewer was parked on a blank page to free them.
void main() {
  test('every step runs, in order, while the viewer is open', () async {
    final ran = <int>[];
    await runViewerOpenSteps(<Future<void> Function()>[
      () async => ran.add(1),
      () async => ran.add(2),
      () async => ran.add(3),
    ], isClosed: () => false);
    expect(ran, [1, 2, 3]);
  });

  test('a viewer closed during a step goes no further', () async {
    final gate = Completer<void>();
    var closed = false;
    final ran = <String>[];
    final opening = runViewerOpenSteps(<Future<void> Function()>[
      () async {
        ran.add('settings');
        await gate.future;
      },
      () async => ran.add('channel'),
      () async => ran.add('load page'),
    ], isClosed: () => closed);

    closed = true;
    gate.complete();
    await opening;

    expect(ran, ['settings']);
  });
}
