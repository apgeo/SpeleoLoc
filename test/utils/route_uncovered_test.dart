import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/route_uncovered.dart';

/// When a screen has the display to itself again after opening others.
void main() {
  late NavigatorState navigator;
  late ModalRoute<Object?> route;
  late bool uncovered;

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: Text('below')));
    final context = tester.element(find.text('below'));
    navigator = Navigator.of(context);
    route = ModalRoute.of(context)!;
    uncovered = false;
  }

  MaterialPageRoute<void> page(String text) =>
      MaterialPageRoute<void>(builder: (_) => Text(text));

  void wait() => unawaited(untilUncovered(route).then((_) => uncovered = true));

  testWidgets('only after the other screen has slid away', (tester) async {
    await show(tester);
    unawaited(navigator.push(page('above')).then((_) => wait()));
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('above'), findsOneWidget);
    expect(uncovered, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('above'), findsNothing);
    expect(uncovered, isTrue);
  });

  testWidgets('not while a screen the other put in its place is up', (
    tester,
  ) async {
    await show(tester);
    unawaited(navigator.push(page('first')).then((_) => wait()));
    await tester.pumpAndSettle();
    unawaited(navigator.pushReplacement(page('second')));
    await tester.pumpAndSettle();
    expect(find.text('second'), findsOneWidget);
    expect(uncovered, isFalse);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(uncovered, isTrue);
  });

  testWidgets('at once when nothing was opened, or it has gone itself', (
    tester,
  ) async {
    await show(tester);
    wait();
    await tester.pump();
    expect(uncovered, isTrue);

    uncovered = false;
    unawaited(navigator.push(page('above')));
    await tester.pumpAndSettle();
    wait();
    unawaited(navigator.pushAndRemoveUntil(page('other'), (_) => false));
    await tester.pumpAndSettle();
    expect(uncovered, isTrue);
  });
}
