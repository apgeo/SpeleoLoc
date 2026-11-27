import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_map_page.dart';
import 'package:speleoloc/services/map/mbtiles_deletion_service.dart';
import 'package:speleoloc/services/map/mbtiles_registry.dart';
import 'package:speleoloc/services/map/tile_disk_cache.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:sqlite3/sqlite3.dart';

/// Deleting an imported map file cannot be undone from the phone, so the
/// page asks first and only a confirmed answer reaches the service.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late Directory dir;
  late AppDatabase db;
  late _RecordingDeletion deletion;
  late ProviderContainer container;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('settings_map_page_test');
    final raw = sqlite3.open(p.join(dir.path, 'area.mbtiles'));
    raw.execute('CREATE TABLE metadata (name TEXT, value TEXT)');
    raw.execute(
      'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, '
      'tile_row INTEGER, tile_data BLOB)',
    );
    raw.close();

    db = AppDatabase.forTesting(NativeDatabase.memory());
    deletion = _RecordingDeletion();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        configurationRepositoryProvider.overrideWithValue(
          ConfigurationRepository(db),
        ),
        mbTilesRegistryProvider.overrideWithValue(_DirectoryRegistry(dir)),
        mbTilesDeletionServiceProvider.overrideWithValue(deletion),
        tileDiskCacheProvider.overrideWith(
          (ref) => Future<TileDiskCache>.error(StateError('no cache here')),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> openPage(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsMapPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapDelete(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.byTooltip('Delete file'), 100);
    await tester.tap(find.byTooltip('Delete file'));
    await tester.pumpAndSettle();
  }

  testWidgets('asks before deleting, naming the file', (tester) async {
    await openPage(tester);
    await tapDelete(tester);

    expect(find.text('Delete area.mbtiles?'), findsOneWidget);
    expect(
      find.text(LocServ.inst.t('map_mbtiles_delete_message')),
      findsOneWidget,
    );
  });

  testWidgets('cancelling keeps the file', (tester) async {
    await openPage(tester);
    await tapDelete(tester);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(deletion.deleted, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('confirming deletes through the service', (tester) async {
    await openPage(tester);
    await tapDelete(tester);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(deletion.deleted, ['area.mbtiles']);
  });
}

class _RecordingDeletion implements MbTilesDeletionService {
  final deleted = <String>[];

  @override
  Future<void> delete(String fileName) async => deleted.add(fileName);
}

/// Lists a test folder instead of the app documents directory, which needs
/// the path_provider platform channel.
class _DirectoryRegistry extends MbTilesRegistry {
  _DirectoryRegistry(this.dir);

  final Directory dir;

  @override
  Future<Directory> ensureDirectory() async => dir;
}
