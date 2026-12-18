import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/viewers/image_gallery_viewer_page.dart';
import 'package:speleoloc/utils/localization.dart';

/// The gallery offers Rename only when its opener can save one, and shows
/// the new title in its header straight away.
void main() {
  setUpAll(() => LocServ.inst.load());

  final photos = [
    for (final n in [1, 2])
      DocumentationFile(
        uuid: Uuid.v7(),
        title: 'Invented photo $n',
        fileName: 'documentation_files/invented_$n.jpg',
        fileSize: 1,
        fileType: 'photo',
      ),
  ];
  // Read after the strings load.
  Finder rename() => find.byTooltip(LocServ.inst.t('rename_document'));

  testWidgets('without a renamer there is no Rename', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ImageGalleryViewerPage(
          images: photos,
          initialIndex: 0,
          docsDir: '/invented-docs',
        ),
      ),
    );

    expect(rename(), findsNothing);
  });

  testWidgets('a rename shows in the header', (tester) async {
    DocumentationFile? asked;
    await tester.pumpWidget(
      MaterialApp(
        home: ImageGalleryViewerPage(
          images: photos,
          initialIndex: 1,
          docsDir: '/invented-docs',
          onRename: (_, doc) async {
            asked = doc;
            return 'Junction from below';
          },
        ),
      ),
    );

    await tester.tap(rename());
    await tester.pump();

    expect(asked?.uuid, photos[1].uuid);
    expect(find.text('Junction from below'), findsOneWidget);
    expect(find.text('Invented photo 2'), findsNothing);
  });
}
