import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/model/sync_set.dart';

/// A set as the sets routes answer it, and the body that rewrites it, read
/// from invented bodies: no recorded exchange carries a set.
void main() {
  Map<String, Object?> aSet({
    Object? cavingGroupId = 'group-7',
    Object? uploadVisibility = 'cavingGroup',
  }) => <String, Object?>{
    'id': 'set-1',
    'name': 'Club phone',
    'revision': 4,
    'rootFeatureIds': <Object?>['root-a', 'root-b'],
    'settings': <String, Object?>{
      'placeCodes': <String, Object?>{'segment': 'AB', 'width': 4},
    },
    'cavingGroupId': ?cavingGroupId,
    'uploadVisibility': ?uploadVisibility,
  };

  test('reads every member of a set', () {
    final set = SyncSet.fromJson(aSet());
    expect(set.id, 'set-1');
    expect(set.name, 'Club phone');
    expect(set.revision, 4);
    expect(set.rootFeatureIds, <String>['root-a', 'root-b']);
    expect(set.settings, aSet()['settings']);
    expect(set.cavingGroupId, 'group-7');
    expect(set.uploadVisibility, SyncVisibility.cavingGroup);
  });

  test('rewrites a set unchanged, against the revision it was read at', () {
    final json = aSet();
    final write = SyncSet.fromJson(json).toWrite().toJson();
    expect(write, <String, Object?>{
      'name': json['name'],
      'cavingGroupId': json['cavingGroupId'],
      'uploadVisibility': json['uploadVisibility'],
      'rootFeatureIds': json['rootFeatureIds'],
      'settings': json['settings'],
      'baseRevision': json['revision'],
    });
  });

  test('a set with no caving group rewrites with none', () {
    final set = SyncSet.fromJson(aSet(cavingGroupId: null));
    expect(set.cavingGroupId, isNull);
    final write = set.toWrite().toJson();
    expect(write.containsKey('cavingGroupId'), isTrue);
    expect(write['cavingGroupId'], isNull);
  });

  test('every known audience reads back as itself', () {
    for (final visibility in SyncVisibility.values) {
      final set = SyncSet.fromJson(aSet(uploadVisibility: visibility.wireName));
      expect(set.uploadVisibility, visibility);
      expect(set.toWrite().toJson()['uploadVisibility'], visibility.wireName);
    }
  });

  test('an audience this build cannot name goes back as it came', () {
    // Read as private, it would be rewritten private on the next save.
    final set = SyncSet.fromJson(aSet(uploadVisibility: 'federation'));
    expect(set.uploadVisibility, SyncVisibility.private);
    expect(set.namesUploadVisibility, isFalse);
    final write = set.toWrite();
    expect(write.toJson()['uploadVisibility'], 'federation');
    // A change of anything else keeps it.
    expect(
      write.copyWith(name: 'Renamed').toJson()['uploadVisibility'],
      'federation',
    );
    // An audience the caver chose replaces it.
    expect(
      write
          .copyWith(uploadVisibility: SyncVisibility.private)
          .toJson()['uploadVisibility'],
      'private',
    );
  });

  test('a set that names no audience reads and rewrites as private', () {
    final set = SyncSet.fromJson(aSet(uploadVisibility: null));
    expect(set.uploadVisibility, SyncVisibility.private);
    expect(set.toWrite().toJson()['uploadVisibility'], 'private');
  });

  test('a create states no revision', () {
    const write = SyncSetWrite(
      name: 'New',
      rootFeatureIds: <String>[],
      settings: <String, Object?>{},
    );
    expect(write.toJson().containsKey('baseRevision'), isFalse);
  });
}
