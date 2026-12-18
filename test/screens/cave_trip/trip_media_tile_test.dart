import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/cave_trip/trip_media_tile.dart';
import 'package:speleoloc/services/trip_media/trip_media_item.dart';

/// A picked still with no platform thumbnail is previewed from the file
/// itself, which can be a full-resolution camera photo: it is decoded at
/// the size the row shows, never whole.
void main() {
  testWidgets('a file preview is decoded at the row\'s size', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TripMediaTile(
            item: TripMediaItem(
              id: 'asset-1',
              kind: TripMediaKind.photo,
              capturedAt: DateTime(2026, 10, 13, 11, 42, 7),
              capturedAtSource: MediaTimeSource.library,
              displayName: 'invented.jpg',
            ),
            assignment: null,
            thumbnail: null,
            localFile: File('invented-missing.jpg'),
            onPickPlace: () {},
            onEditTime: () {},
            onToggleSelected: (_) {},
            onClear: () {},
          ),
        ),
      ),
    );

    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<ResizeImage>());
    final resize = image.image as ResizeImage;
    final dpr = tester.view.devicePixelRatio;
    expect(resize.width, lessThanOrEqualTo((48 * dpr * 2).ceil()));
  });
}
