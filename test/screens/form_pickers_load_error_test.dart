import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/add_new_cave.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/add_cave_place_popup.dart';
import 'package:speleoloc/widgets/inline_load_retry.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// A form whose area list cannot be read says so beside the field and offers
/// a retry; saving meanwhile keeps the area the cave already has.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FlakyCaves caves;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveRepositoryProvider.overrideWith(
          (ref) => caves = _FlakyCaves(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  String t(String key) => LocServ.inst.t(key);

  /// A page with a button that opens [open] on top of it.
  Future<void> host(
    WidgetTester tester,
    Future<void> Function(BuildContext) open,
  ) async {
    await pumpScreen(
      tester,
      container,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settleWithRealTime(tester);
  }

  testWidgets('cave form: retry row, then the area list', (tester) async {
    late Cave cave;
    await tester.runAsync(() async {
      final repo = container.read(caveRepositoryProvider);
      final area = await repo.addSurfaceArea(title: 'Invented plateau');
      final id = await repo.addCave('Invented cave', surfaceAreaUuid: area);
      cave = (await repo.findById(id))!;
    });
    caves.failing = true;
    await host(
      tester,
      (context) => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => CaveFormPage(cave: cave))),
    );

    expect(find.byType(InlineLoadRetry), findsOneWidget);
    expect(find.text(t('load_failed_message')), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<Uuid?>), findsNothing);

    caves.failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(InlineLoadRetry), findsNothing);
    expect(find.text('Invented plateau'), findsOneWidget);
  });

  testWidgets('cave form: saving while the areas failed keeps the area', (
    tester,
  ) async {
    late Cave cave;
    late Uuid area;
    await tester.runAsync(() async {
      final repo = container.read(caveRepositoryProvider);
      area = await repo.addSurfaceArea(title: 'Invented plateau');
      final id = await repo.addCave('Invented cave', surfaceAreaUuid: area);
      cave = (await repo.findById(id))!;
    });
    caves.failing = true;
    await host(
      tester,
      (context) => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => CaveFormPage(cave: cave))),
    );
    expect(find.byType(InlineLoadRetry), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, 'Renamed cave');
    caves.failing = false;
    await tester.tap(find.text(t('save')));
    await settleWithRealTime(tester);

    final saved = await tester.runAsync(
      () => container.read(caveRepositoryProvider).findById(cave.uuid),
    );
    expect(saved!.title, 'Renamed cave');
    expect(saved.surfaceAreaUuid, area);
  });

  testWidgets('add place popup: retry row, then the area list', (tester) async {
    late Uuid cave;
    await tester.runAsync(() async {
      final repo = container.read(caveRepositoryProvider);
      cave = await repo.addCave('Invented cave');
      await repo.addCaveArea(cave, 'Invented gallery');
    });
    caves.failing = true;
    await host(
      tester,
      (context) => showDialog<void>(
        context: context,
        builder: (_) => AddCavePlacePopup(caveUuid: cave),
      ),
    );

    expect(find.byType(InlineLoadRetry), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<Uuid?>), findsNothing);

    caves.failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(InlineLoadRetry), findsNothing);
    expect(find.byType(DropdownButtonFormField<Uuid?>), findsOneWidget);
  });
}

class _FlakyCaves extends CaveRepository {
  _FlakyCaves(super.db, super.user, super.logger);

  bool failing = false;

  @override
  Future<List<CaveArea>> getCaveAreas(Uuid caveUuid) async {
    if (failing) throw StateError('invented failure');
    return super.getCaveAreas(caveUuid);
  }

  @override
  Future<List<SurfaceArea>> getSurfaceAreas() async {
    if (failing) throw StateError('invented failure');
    return super.getSurfaceAreas();
  }
}
