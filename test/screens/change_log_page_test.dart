import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/change_log_page.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/pump_app.dart';

/// The change log lists what was changed, when, and by whom. Every entry
/// here is invented.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late AppDatabase db;
  late ProviderContainer container;

  String t(String key) => LocServ.inst.t(key);

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    // The tour switch that pumpScreen turns off is stored through it.
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> open(WidgetTester tester, {bool embedded = false}) =>
      pumpScreen(tester, container, ChangeLogPage(embedded: embedded));

  /// Writes one change-log entry with [fields] as its old values.
  Future<Uuid> entry(
    WidgetTester tester, {
    required String table,
    required Uuid entity,
    required int type,
    required int at,
    Uuid? by,
    Map<String, Object> fields = const {},
  }) async {
    final change = Uuid.v7();
    await tester.runAsync(() async {
      await db
          .into(db.changeLog)
          .insert(
            ChangeLogCompanion.insert(
              uuid: change,
              entityTable: table,
              entityUuid: entity,
              changeType: type,
              changedAt: at,
              changedByUserUuid: Value(by),
            ),
          );
      for (final f in fields.entries) {
        final value = f.value;
        await db
            .into(db.changeLogField)
            .insert(
              ChangeLogFieldCompanion.insert(
                changeUuid: change,
                fieldName: f.key,
                oldValueShort: Value(
                  value is Uint8List
                      ? value
                      : Uint8List.fromList(utf8.encode('$value')),
                ),
              ),
            );
      }
    });
    return change;
  }

  Future<Uuid> user(
    WidgetTester tester,
    String username, {
    String? firstName,
    String? lastName,
  }) async {
    final uuid = Uuid.v7();
    await tester.runAsync(
      () => db
          .into(db.users)
          .insert(
            UsersCompanion.insert(
              uuid: uuid,
              username: username,
              firstName: Value(firstName),
              lastName: Value(lastName),
              createdAt: const Value(1),
              updatedAt: const Value(1),
            ),
          ),
    );
    return uuid;
  }

  testWidgets('says so when nothing was changed', (tester) async {
    await open(tester);

    expect(find.text(t('no_change_log')), findsOneWidget);
    expect(find.text(t('change_log')), findsOneWidget);
  });

  testWidgets('lists the newest change first, with its operation, entity '
      'table and who made it', (tester) async {
    final ana = await user(
      tester,
      'invented_ana',
      firstName: 'Ana',
      lastName: 'Invented',
    );
    final bob = await user(tester, 'invented_bob');
    await entry(
      tester,
      table: 'cave_places',
      entity: Uuid.v7(),
      type: ChangeType.insert,
      at: DateTime(2026, 11, 1, 9).millisecondsSinceEpoch,
      by: ana,
    );
    await entry(
      tester,
      table: 'caves',
      entity: Uuid.v7(),
      type: ChangeType.update,
      at: DateTime(2026, 11, 2, 9).millisecondsSinceEpoch,
      by: bob,
    );
    await open(tester);

    final first = tester.getTopLeft(
      find.textContaining('${t('change_update')} · caves'),
    );
    final second = tester.getTopLeft(find.textContaining('cave places'));
    expect(first.dy, lessThan(second.dy));
    expect(
      find.textContaining('${t('change_insert')} · cave places'),
      findsOneWidget,
    );
    expect(
      find.textContaining('${t('change_by')} invented_ana (Ana Invented)'),
      findsOneWidget,
    );
    expect(
      find.textContaining('${t('change_by')} invented_bob'),
      findsOneWidget,
    );
    expect(find.textContaining('2026-11-01 09:00:00'), findsOneWidget);
  });

  testWidgets('names the entity from the table it lives in', (tester) async {
    final cave = await tester.runAsync(
      () => container.read(caveRepositoryProvider).addCave('Invented Cave'),
    );
    await entry(
      tester,
      table: 'caves',
      entity: cave!,
      type: ChangeType.update,
      at: DateTime(2026, 11, 2).millisecondsSinceEpoch,
    );
    await open(tester);

    // Adding the cave is logged too.
    expect(find.textContaining('caves: Invented Cave'), findsNWidgets(2));
  });

  testWidgets('a deleted entity is named from its old title', (tester) async {
    await entry(
      tester,
      table: 'caves',
      entity: Uuid.v7(),
      type: ChangeType.delete,
      at: DateTime(2026, 11, 2).millisecondsSinceEpoch,
      fields: {'title': 'Invented Gone Cave'},
    );
    await open(tester);

    expect(
      find.textContaining('${t('change_delete')} · caves: Invented Gone Cave'),
      findsOneWidget,
    );
  });

  testWidgets('a change by nobody shows a dash, one by a user since removed '
      'still names them', (tester) async {
    final gone = await user(tester, 'invented_gone');
    await entry(
      tester,
      table: 'caves',
      entity: Uuid.v7(),
      type: ChangeType.update,
      at: DateTime(2026, 11, 2).millisecondsSinceEpoch,
    );
    await entry(
      tester,
      table: 'cave_areas',
      entity: Uuid.v7(),
      type: ChangeType.update,
      at: DateTime(2026, 11, 3).millisecondsSinceEpoch,
      by: gone,
    );
    await tester.runAsync(
      () => (db.update(db.users)..where((u) => u.uuid.equalsValue(gone))).write(
        UsersCompanion(
          deletedAt: Value(DateTime(2026, 11, 4).millisecondsSinceEpoch),
        ),
      ),
    );
    await open(tester);

    expect(find.textContaining('${t('change_by')} —'), findsOneWidget);
    expect(
      find.textContaining('${t('change_by')} invented_gone'),
      findsOneWidget,
    );
  });

  testWidgets('an entry with old values expands to show them', (tester) async {
    await entry(
      tester,
      table: 'caves',
      entity: Uuid.v7(),
      type: ChangeType.update,
      at: DateTime(2026, 11, 2).millisecondsSinceEpoch,
      fields: {
        'description': 'invented old text',
        'blob': Uint8List.fromList([0xff, 0xfe, 0x01]),
      },
    );
    await open(tester);

    expect(find.text('description'), findsNothing);
    await tester.tap(find.textContaining('${t('change_update')} · caves'));
    await tester.pumpAndSettle();

    expect(find.text(t('change_fields')), findsOneWidget);
    expect(find.text('description'), findsOneWidget);
    expect(find.text('invented old text'), findsOneWidget);
    expect(find.text('0xfffe01'), findsOneWidget);
  });

  testWidgets('embedded, it is only the list, with no bar of its own', (
    tester,
  ) async {
    await open(tester, embedded: true);

    expect(find.byType(AppBar), findsNothing);
    expect(find.text(t('no_change_log')), findsOneWidget);
  });

  testWidgets('a log that cannot be read offers a retry and does not show '
      'the error text', (tester) async {
    final broken = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(broken.close);
    await tester.runAsync(() async {
      await broken.customStatement('DROP TABLE change_log_field');
      await broken.customStatement('DROP TABLE change_log');
    });
    final unreadable = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(broken)],
    );
    addTearDown(unreadable.dispose);
    await pumpScreen(tester, unreadable, const ChangeLogPage());

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);
    // What the database said stays in the log.
    expect(find.textContaining('change_log'), findsNothing);
    expect(find.textContaining('SqliteException'), findsNothing);

    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester, rounds: 3);
    expect(find.byType(LoadErrorView), findsOneWidget);
  });
}
