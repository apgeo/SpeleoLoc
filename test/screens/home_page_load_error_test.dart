import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/home_page.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// A cave list that cannot be read says so and offers a retry, instead of
/// showing an empty list that reads as "no caves".
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late bool failing;

  setUp(() {
    failing = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveRepositoryProvider.overrideWith(
          (ref) => _FlakyCaves(
            () => failing,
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

  testWidgets('home page: error view, retry, cave list', (tester) async {
    await tester.runAsync(
      () => container.read(caveRepositoryProvider).addCave('Invented cave'),
    );
    failing = true;
    await pumpScreen(tester, container, const HomePage(title: 'Invented'));

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text(LocServ.inst.t('error_loading_caves')), findsOneWidget);
    expect(find.text('Invented cave'), findsNothing);

    failing = false;
    await tester.tap(find.text(LocServ.inst.t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text('Invented cave'), findsOneWidget);

    // The page's watch on the caves ends with a timer of drift's.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}

class _FlakyCaves extends CaveRepository {
  _FlakyCaves(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<List<Cave>> getCaves() async {
    if (_failing()) throw StateError('invented failure');
    return super.getCaves();
  }
}
