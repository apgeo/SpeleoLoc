import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/cave_place_qr_generator.dart';

/// A place with no code to encode gets no square, on a sheet or as an
/// image, and the result says how many were left out. Places are invented.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final cave = Uuid.v7();
  CavePlace place(String title, {String? qcri, String? pci}) => CavePlace(
    uuid: Uuid.v7(),
    title: title,
    caveUuid: cave,
    qrCodeResourceIdentifier: qcri,
    placeCodeIdentifier: pci,
    isEntrance: 0,
    isMainEntrance: 0,
  );

  final places = [
    place('Coded', qcri: 'qinvent1'),
    place('Bare'),
    place('Numbered', pci: 'PCI00001'),
    place('Also bare'),
  ];

  test('a sheet leaves out places with no code and counts them', () async {
    final result = await CavePlaceQRCodePDFGenerator().generate(
      places,
      const GenerationPreferences(),
    );
    expect(result.files, hasLength(1));
    expect(result.skippedWithoutCode, 2);
  });

  test('images are built only for places with a code', () async {
    final result = await CavePlaceQRCodePDFGenerator().generate(
      places,
      const GenerationPreferences(asPdf: false, exportImagesAsZip: false),
    );
    expect(result.files.map((f) => f.name), ['Coded.png', 'Numbered.png']);
    expect(result.skippedWithoutCode, 2);
    expect(result.zipBytes, isNull);
  });

  test('no place with a code gives no file at all', () async {
    final result = await CavePlaceQRCodePDFGenerator().generate([
      place('Bare'),
    ], const GenerationPreferences());
    expect(result.files, isEmpty);
    expect(result.skippedWithoutCode, 1);
  });

  test('an empty QR code field falls back to the place code', () async {
    final result = await CavePlaceQRCodePDFGenerator().generate([
      place('Emptied', qcri: '', pci: 'PCI00002'),
      place('Blank both', qcri: '  ', pci: ''),
    ], const GenerationPreferences(asPdf: false, exportImagesAsZip: false));
    expect(result.files.map((f) => f.name), ['Emptied.png']);
    expect(result.skippedWithoutCode, 1);
  });

  test('every place with a code gives no skipped count', () async {
    final result = await CavePlaceQRCodePDFGenerator().generate([
      place('Coded', qcri: 'qinvent1'),
    ], const GenerationPreferences());
    expect(result.skippedWithoutCode, 0);
  });
}
