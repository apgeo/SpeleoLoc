import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_unavailable.dart';

void main() {
  testWidgets('the notice sits on the theme surface, not on the viewer black', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: const ColorScheme.light()),
        home: const Scaffold(
          backgroundColor: Colors.black,
          body: ModelViewerUnavailable(),
        ),
      ),
    );

    final backdrop = tester.widget<ColoredBox>(
      find.descendant(
        of: find.byType(ModelViewerUnavailable),
        matching: find.byType(ColoredBox),
      ),
    );
    final surface = const ColorScheme.light().surface;
    expect(backdrop.color, surface);

    // Dark text on the viewer's black would be unreadable.
    final text = tester.widget<Text>(find.byType(Text));
    final style = DefaultTextStyle.of(tester.element(find.byType(Text)));
    final color = text.style?.color ?? style.style.color;
    expect(
      (color!.computeLuminance() - surface.computeLuminance()).abs(),
      greaterThan(0.4),
    );
  });
}
