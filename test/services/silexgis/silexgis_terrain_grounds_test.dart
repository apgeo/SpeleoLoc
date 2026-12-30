import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_terrain_grounds.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';

import '../../support/invented_installation.dart';

/// Which ground the caver's installations have, and what that says of ground
/// copied from them before.
void main() {
  late InventedInstallation club;
  late List<InventedInstallation> all;

  setUp(() => all = [club = InventedInstallation()]);

  SilexgisTerrainGrounds service() => SilexgisTerrainGrounds(
    profiles: () async => [for (final one in all) one.profile],
    sessionBuilder: (profile) =>
        all.firstWhere((one) => one.uuid == profile.profileUuid).session(),
    patience: const Duration(milliseconds: 300),
  );
  Future<OfferedGrounds> ask() => service().ask();

  test('tells what can be copied, and from where', () async {
    club.grounds = [
      InventedInstallation.ground(offset: 41.5, isDrawn: true),
      InventedInstallation.ground(id: 'g-0', attribution: ' ', licence: null),
    ];
    final [ground, older] = (await ask()).offered;
    expect(ground.origin.serverName, 'Clubul Speo Example');
    expect(ground.origin.server, 'https://club.example.org:443');
    expect(ground.origin.version, 'v-1');
    expect('${ground.address}', 'https://club.example.org/terrain/builds/g-1/');
    expect(ground.isOnServer, isTrue);
    expect(ground.heightOffsetM, 41.5);
    expect(ground.isDrawn, isTrue);
    expect(ground.licence, 'Free for any use');
    expect(older.attribution, isNull, reason: 'nothing to read in it');
    expect(older.licence, isNull);
    expect(older.sourceId, isNot(ground.sourceId));
  });

  test('without a server nobody is asked', () async {
    all.clear();
    expect(await service().hasServer(), isFalse);
    expect((await ask()).offered, isEmpty);
  });

  test('where the feature is not named the list is not asked for', () async {
    club.announces = false;
    expect((await ask()).offered, isEmpty);
    expect(
      club.asked.where((uri) => uri.path == SilexgisContract.terrainPath),
      isEmpty,
    );
  });

  test('one installation that fails does not hide another', () async {
    all.add(
      InventedInstallation(
        uuid: 'p-2',
        name: 'Other club',
        address: 'https://other.example.org',
      ),
    );
    club.reachable = false;
    expect((await ask()).offered.single.origin.serverName, 'Other club');
  });

  test('two accounts on one installation name its ground once', () async {
    all.add(InventedInstallation(uuid: 'p-2', name: 'Again'));
    expect((await ask()).offered, hasLength(1));
  });

  group('a copy', () {
    late ServerGroundOrigin copied;
    setUp(() async => copied = (await ask()).offered.single.origin);

    Future<bool> outOfDate() async => (await ask()).isOutOfDate(copied);

    test('of what is still there is up to date', () async {
      expect(await outOfDate(), isFalse);
      club.grounds.insert(0, InventedInstallation.ground(id: 'g-2'));
      expect(await outOfDate(), isFalse, reason: 'its own is still listed');
    });

    test('whose id is gone is out of date', () async {
      club.grounds = [InventedInstallation.ground(id: 'g-2')];
      expect(await outOfDate(), isTrue);
    });

    test('whose version changed is out of date', () async {
      club.grounds = [InventedInstallation.ground(version: 'v-2')];
      expect(await outOfDate(), isTrue);
    });

    test('from a server with no ground left is out of date', () async {
      club.announces = false;
      expect(await outOfDate(), isTrue);
    });

    test('says nothing while the server cannot be asked', () async {
      club.grounds = [];
      club.reachable = false;
      expect(await outOfDate(), isFalse, reason: 'offline');
      club.reachable = true;
      club.signedIn = false;
      expect(await outOfDate(), isFalse, reason: 'signed out');
      club.signedIn = true;
      final never = Completer<void>();
      club.delay = never.future;
      expect(await outOfDate(), isFalse, reason: 'no answer in time');
      never.complete();
      club.delay = null;
      club.grounds = [
        {'id': 'g-9'},
      ];
      expect(await outOfDate(), isFalse, reason: 'an answer without sense');
      club.grounds = [];
      expect(await outOfDate(), isTrue, reason: 'and now it said so');
    });

    test('of a ground with an address of no use is not gone', () async {
      club.grounds = [InventedInstallation.ground(url: 'http://evil.example/')];
      final grounds = await ask();
      expect(grounds.offered, isEmpty);
      expect(grounds.isOutOfDate(copied), isFalse);
    });
  });

  test('the address of the tiles, relative or not', () {
    Uri? of(String url, [String base = 'https://club.example.org']) =>
        SilexgisTerrainGrounds.addressOf(url, Uri.parse(base));

    expect('${of('/t/g/')}', 'https://club.example.org/t/g/');
    expect('${of('/t/g')}', 'https://club.example.org/t/g/');
    expect('${of('t/g/')}', 'https://club.example.org/t/g/');
    for (final base in ['https://x.example/gis', 'https://x.example/gis/']) {
      expect('${of('/t/g/', base)}', 'https://x.example/gis/t/g/');
    }
    expect(
      '${of('/t/', 'https://x.example:8443')}',
      'https://x.example:8443/t/',
    );
    expect('${of('https://tiles.example/g/')}', 'https://tiles.example/g/');
    expect('${of('//tiles.example/g/')}', 'https://tiles.example/g/');
    for (final bad in [
      'http://tiles.example/g/',
      'file:///etc/',
      'https://user:secret@tiles.example/g/',
      'https://mapterhorn.com%2f.tiles.example/g/',
      'https://tiles.example%00/g/',
      '/t/g/?token=x',
      '/t/g/#x',
      'https:///g/',
      '::',
    ]) {
      expect(of(bad), isNull, reason: bad);
    }
  });

  test('texts without end are cut, and names without end not taken', () async {
    club.grounds = [
      InventedInstallation.ground(
        attribution: 'Made\n\n\nby  ${'ș' * 10000}',
        licence: '${'x' * 499}\u{1F5FA}${'x' * 100}',
      ),
      InventedInstallation.ground(id: 'g' * 5000),
      InventedInstallation.ground(id: 'g-2', version: 'v' * 5000),
    ];
    final answer = await ask();
    final ground = answer.offered.single;
    expect(ground.attribution, startsWith('Made by ș'));
    expect(ground.attribution, hasLength(501));
    expect(ground.licence, '${'x' * 499}…');
    // Still ground the server has.
    expect(answer.heightOffsetsM, hasLength(3));
  });

  test('says whether the site that is asked knows the caver', () async {
    club.grounds = [
      InventedInstallation.ground(url: 'https://tiles.example/g/'),
    ];
    final ground = (await ask()).offered.single;
    expect(ground.isOnServer, isFalse);
    expect(ground.siteName, 'tiles.example');
  });
}
