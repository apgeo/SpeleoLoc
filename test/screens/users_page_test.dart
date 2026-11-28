import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/user_edit_dialog.dart';
import 'package:speleoloc/screens/settings/users_page.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The users page lists the people the data is attributed to, picks who is
/// using this device, and adds and edits people through the dialog. Every
/// name here is invented.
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
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<Uuid> seed(
    WidgetTester tester,
    String username, {
    String? firstName,
    String? lastName,
    String? details,
  }) async {
    final author = await tester.runAsync(
      () => container.read(currentUserServiceProvider).currentOrSystem(),
    );
    final uuid = await tester.runAsync(
      () => container
          .read(userRepositoryProvider)
          .addUser(
            username: username,
            firstName: firstName,
            lastName: lastName,
            details: details,
            authorUserUuid: author,
          ),
    );
    return uuid!;
  }

  Future<void> open(WidgetTester tester) =>
      pumpScreenWithToasts(tester, container, const UsersPage());

  Future<List<User>> rows(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.users).get()))!;

  Finder tileOf(String username) => find.widgetWithText(ListTile, username);

  Future<void> afterSave(WidgetTester tester) async {
    await settleWithRealTime(tester, rounds: 4);
    await tester.pumpAndSettle();
  }

  testWidgets('says so when there is nobody yet', (tester) async {
    await open(tester);

    expect(find.text(t('no_users')), findsOneWidget);
  });

  testWidgets('lists each person with the name, or else the details', (
    tester,
  ) async {
    await seed(tester, 'invented_ana', firstName: 'Ana', lastName: 'Invented');
    await seed(tester, 'invented_bob', details: 'Surface support');
    await seed(tester, 'invented_cora');
    await open(tester);

    expect(find.text('invented_ana'), findsOneWidget);
    expect(find.text('Ana Invented'), findsOneWidget);
    expect(find.text('Surface support'), findsOneWidget);
    expect(find.text('invented_cora'), findsOneWidget);
  });

  testWidgets('people are listed by name, or by username when they have '
      'none, in Romanian alphabet order', (tester) async {
    await seed(tester, 'u_zeta', firstName: 'Zeta', lastName: 'Invented');
    await seed(tester, 'u_t', firstName: 'Țara', lastName: 'Invented');
    await seed(tester, 'u_s', firstName: 'Şerban', lastName: 'Invented');
    await seed(tester, 'u_sava', firstName: 'Sava');
    await seed(tester, 'zz_nameless');
    await open(tester);

    double top(String username) => tester.getTopLeft(tileOf(username)).dy;
    final order = ['u_sava', 'u_s', 'u_t', 'u_zeta', 'zz_nameless'];
    for (var i = 1; i < order.length; i++) {
      expect(top(order[i - 1]), lessThan(top(order[i])), reason: order[i]);
    }
  });

  testWidgets('the automatic user is listed like anyone else, because the '
      'data it wrote is attributed to it', (tester) async {
    await seed(tester, 'invented_ana');
    await open(tester);

    expect(find.text(CurrentUserService.systemUsername), findsOneWidget);
  });

  testWidgets('the selected person is marked, the others can be selected', (
    tester,
  ) async {
    final ana = await seed(tester, 'invented_ana');
    await seed(tester, 'invented_bob');
    await tester.runAsync(
      () => container.read(currentUserServiceProvider).setCurrentUser(ana),
    );
    await open(tester);

    expect(
      find.descendant(
        of: tileOf('invented_ana'),
        matching: find.text(t('current_user')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tileOf('invented_bob'),
        matching: find.text(t('select')),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: tileOf('invented_bob'),
        matching: find.text(t('select')),
      ),
    );
    await settleWithRealTime(tester, rounds: 3);

    expect(
      find.descendant(
        of: tileOf('invented_bob'),
        matching: find.text(t('current_user')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tileOf('invented_ana'),
        matching: find.text(t('select')),
      ),
      findsOneWidget,
    );
    final stored = await tester.runAsync(
      () => container
          .read(configurationRepositoryProvider)
          .readString(ConfigKey.currentUserUuid),
    );
    final bob = (await rows(
      tester,
    )).firstWhere((u) => u.username == 'invented_bob');
    expect(stored, bob.uuid.toString());
  });

  testWidgets('a list that cannot be read says so', (tester) async {
    final failing = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        usersStreamProvider.overrideWith(
          (ref) => Stream<List<User>>.error(StateError('invented: unreadable')),
        ),
      ],
    );
    addTearDown(failing.dispose);
    initRootContainer(failing);

    await pumpScreenWithToasts(tester, failing, const UsersPage());

    expect(find.text(t('users_load_failed')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('the add button opens the dialog, and a saved person is listed', (
    tester,
  ) async {
    await seed(tester, 'invented_ana');
    await open(tester);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.byType(UserEditDialog), findsOneWidget);
    expect(find.text(t('add_user')), findsWidgets);

    await tester.enterText(find.byType(TextField).at(0), 'invented_dan');
    await tester.enterText(find.byType(TextField).at(1), 'Dan');
    await tester.tap(find.text(t('save')));
    await afterSave(tester);

    expect(find.byType(UserEditDialog), findsNothing);
    expect(find.text('invented_dan'), findsOneWidget);
    expect(find.text('Dan'), findsOneWidget);
    final added = (await rows(
      tester,
    )).where((u) => u.username == 'invented_dan');
    expect(added.single.firstName, 'Dan');
  });

  testWidgets('cancelling the dialog adds nobody', (tester) async {
    await seed(tester, 'invented_ana');
    await open(tester);
    final before = (await rows(tester)).length;

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'invented_dan');
    await tester.tap(find.text(t('cancel')));
    await tester.pumpAndSettle();

    expect(find.byType(UserEditDialog), findsNothing);
    expect(find.text('invented_dan'), findsNothing);
    expect((await rows(tester)).length, before);
  });

  testWidgets('tapping a person edits them: the dialog starts from what is '
      'stored and the list shows the change', (tester) async {
    await seed(tester, 'invented_ana', firstName: 'Ana');
    await open(tester);

    await tester.tap(tileOf('invented_ana'));
    await tester.pumpAndSettle();
    expect(find.text(t('edit_user')), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text,
      'invented_ana',
    );
    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
      'Ana',
    );

    await tester.enterText(find.byType(TextField).at(1), 'Anca');
    await tester.tap(find.text(t('save')));
    await afterSave(tester);

    expect(find.text('Anca'), findsOneWidget);
    final ana = (await rows(
      tester,
    )).singleWhere((u) => u.username == 'invented_ana');
    expect(ana.firstName, 'Anca');
  });

  testWidgets('a person cannot be renamed to the reserved name', (
    tester,
  ) async {
    await seed(tester, 'invented_ana');
    await open(tester);

    await tester.tap(tileOf('invented_ana'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'System');
    await tester.tap(find.text(t('save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(t('username_reserved')), findsOneWidget);
    expect(find.byType(UserEditDialog), findsOneWidget);
    expect(
      (await rows(tester)).where((u) => u.username == 'invented_ana'),
      hasLength(1),
    );
    await drainToasts(tester);
  });

  testWidgets('the automatic user can be edited and keeps its name', (
    tester,
  ) async {
    await seed(tester, 'invented_ana');
    await open(tester);

    await tester.tap(tileOf(CurrentUserService.systemUsername));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(3), 'Stands for nobody');
    await tester.tap(find.text(t('save')));
    await afterSave(tester);

    expect(find.byType(UserEditDialog), findsNothing);
    final system = (await rows(
      tester,
    )).singleWhere((u) => u.username == CurrentUserService.systemUsername);
    expect(system.details, 'Stands for nobody');
  });
}
