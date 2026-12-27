import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/location_protection_repository.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_address.dart';

import '../../support/protection_marks.dart';
import '../../support/sync_device.dart';

/// The protection mark on its way from one phone to another. Every cave is
/// invented.
void main() {
  late SyncTestDevice a, b;
  late Directory tmp;
  late Uuid cave;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    a = await SyncTestDevice.create();
    b = await SyncTestDevice.create();
    tmp = await Directory.systemTemp.createTemp('protection_travel_');
    cave = await a.caves.addCave('Invented cave');
  });
  tearDown(() async {
    await a.dispose();
    await b.dispose();
    await tmp.delete(recursive: true);
  });

  Future<List<String>> protectedOn(SyncTestDevice phone) async => [
    for (final c in await ProtectedCavesService(
      phone.db,
    ).protectedCavesIn(const LeavingEverything()))
      c.title,
  ];

  test('a second phone that receives the cave knows it is protected, and '
      'hears when it no longer is', () async {
    await markProtection(a.db, cave, at: DateTime.utc(2026, 10));
    await a.sendTo(b, tmp, 'one');
    expect(await protectedOn(b), ['Invented cave']);

    await markProtection(a.db, cave, on: false, at: DateTime.utc(2026, 11));
    await a.sendTo(b, tmp, 'two');
    expect(await protectedOn(b), isEmpty);
  });

  test('what another phone read earlier does not undo what this one read '
      'later', () async {
    await a.sendTo(b, tmp, 'cave');
    await markProtection(a.db, cave, at: DateTime.utc(2026, 11));
    await markProtection(b.db, cave, on: false, at: DateTime.utc(2026, 10));
    await b.sendTo(a, tmp, 'older');
    expect(await protectedOn(a), ['Invented cave']);
  });

  test('of two marks with one stamp, "protected" stands', () async {
    final marks = LocationProtectionRepository(a.db);
    final at = DateTime.utc(2026, 10);
    await markProtection(a.db, cave, on: false, at: at);
    final open = await marks.dump();
    await markProtection(a.db, cave, at: at);
    final guarded = await marks.dump();

    await marks.mergeReceived(open);
    expect(await protectedOn(a), ['Invented cave']);
    await markProtection(a.db, cave, on: false, at: at);
    await marks.mergeReceived(guarded);
    expect(await protectedOn(a), ['Invented cave']);
  });

  test('an entry this app cannot read costs neither the others nor the '
      'import', () async {
    await markProtection(a.db, cave);
    final good = await LocationProtectionRepository(a.db).dump();
    await a.sendTo(b, tmp, 'x');
    await b.db.delete(b.db.locationProtection).go();
    await LocationProtectionRepository(b.db).mergeReceived([
      {'entityUuid': 7},
      ...good,
    ]);
    expect(await protectedOn(b), ['Invented cave']);
  });

  test('an archive of an app that knows no marks leaves the ones here '
      'alone', () async {
    await a.sendTo(b, tmp, 'cave');
    await markProtection(b.db, cave);
    final file = await a.export(tmp, 'plain');
    final older = Archive();
    for (final f in ZipDecoder().decodeBytes(file.readAsBytesSync())) {
      if (f.name == 'location_protection.jsonl') continue;
      older.addFile(ArchiveFile(f.name, f.size, f.content));
    }
    expect(older.length, greaterThan(1));
    final olderFile = File(p.join(tmp.path, 'older.zip'))
      ..writeAsBytesSync(ZipEncoder().encode(older));
    await b.sync.importFromZip(olderFile.path);
    expect(await protectedOn(b), ['Invented cave']);
  });

  test('the marks travel beside the archived tables, so older apps still '
      'take the archive', () async {
    await markProtection(a.db, cave);
    final file = await a.export(tmp, 'stamp');
    final entries = ZipDecoder().decodeBytes(file.readAsBytesSync());
    expect(entries.findFile('tables/location_protection.jsonl'), isNull);
    final manifest =
        jsonDecode(utf8.decode(entries.findFile('manifest.json')!.content))
            as Map<String, dynamic>;
    expect(manifest.values, contains(34));
    // Which club's server it is stays unsaid.
    final sent = utf8.decode(
      entries.findFile('location_protection.jsonl')!.content,
    );
    expect(sent, contains(inventedInstallation));
    expect(sent, isNot(contains('http')));
  });

  test('a mark whose cave is no longer here stays behind', () async {
    await markProtection(a.db, Uuid.v7());
    expect(await LocationProtectionRepository(a.db).dump(), isEmpty);
  });

  test('a whole database merged in brings its marks', () async {
    await markProtection(a.db, cave);
    final file = File(p.join(tmp.path, 'whole.sqlite'));
    await a.db.customStatement('VACUUM INTO ?', [file.path]);
    await b.sync.importFromDatabaseFile(file);
    expect(await protectedOn(b), ['Invented cave']);
  });

  test('every way of writing one address is one installation', () {
    final keys = {
      for (final address in [
        'https://Club.Example',
        'https://club.example/',
        ' https://club.example:443',
      ])
        SilexgisServerAddress.identityOf(address),
    };
    expect(keys, hasLength(1));
    expect(
      SilexgisServerAddress.identityOf('https://club.example/other'),
      isNot(keys.single),
    );
  });
}
