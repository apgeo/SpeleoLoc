import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/cave_place_qr_generator.dart';

/// The PNG image path must render the configured label
/// template (like the PDF path does), not just the place title.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CavePlace place() => CavePlace(
    uuid: Uuid.v7(),
    title: 'Entrance',
    caveUuid: Uuid.v7(),
    placeCodeIdentifier: 'PCI123',
    depthInCave: -12.5,
    isEntrance: 0,
    isMainEntrance: 0,
  );

  const base = GenerationPreferences(
    asPdf: false,
    includeTitle: true,
    qrSizePx: 120,
    imagePaddingPx: 8,
  );

  test('label template changes the rendered image', () async {
    final p = place();
    final titleOnly = await QrImageRenderer.render(
      p,
      const GenerationPreferences(
        asPdf: false,
        includeTitle: true,
        qrSizePx: 120,
        imagePaddingPx: 8,
        labelTemplate: '@place_title',
      ),
    );
    final withDepth = await QrImageRenderer.render(
      p,
      const GenerationPreferences(
        asPdf: false,
        includeTitle: true,
        qrSizePx: 120,
        imagePaddingPx: 8,
        labelTemplate: '@place_title, @depth',
      ),
    );

    // Same QR payload, different label → different pixels. Pre-fix both
    // ignored the template and drew only the title, producing identical
    // bytes.
    expect(titleOnly, isNotEmpty);
    expect(withDepth, isNotEmpty);
    expect(withDepth, isNot(equals(titleOnly)));
  });

  test('includeTitle=false omits the label', () async {
    final p = place();
    final withLabel = await QrImageRenderer.render(p, base);
    final noLabel = await QrImageRenderer.render(
      p,
      const GenerationPreferences(
        asPdf: false,
        includeTitle: false,
        qrSizePx: 120,
        imagePaddingPx: 8,
      ),
    );
    expect(withLabel, isNot(equals(noLabel)));
  });

  test('the QR background colour is painted under the QR', () async {
    const qrBg = 0xFFFFEE00;
    const pageBg = 0xFF202020;
    final png = await QrImageRenderer.render(
      place(),
      const GenerationPreferences(
        asPdf: false,
        includeTitle: true,
        qrSizePx: 120,
        imagePaddingPx: 8,
        backgroundColor: pageBg,
        qrBgColor: qrBg,
      ),
    );
    final image = img.decodePng(png)!;

    int argb(int x, int y) {
      final p = image.getPixel(x, y);
      return (p.a.toInt() << 24) |
          (p.r.toInt() << 16) |
          (p.g.toInt() << 8) |
          p.b.toInt();
    }

    // Inside the quiet zone above the QR's top-left corner.
    expect(argb(4, 4), qrBg);
    // The label's strip keeps the image background.
    expect(argb(1, image.height - 2), pageBg);
  });
  test('an image file name keeps a Romanian title readable', () async {
    final p = place().copyWith(title: 'Peștera Mică');
    final result = await CavePlaceQRCodePDFGenerator().generate([p], base);

    expect(result.files.single.name, 'Pestera_Mica.png');
  });
}
