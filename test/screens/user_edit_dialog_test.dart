import 'dart:async';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/user_edit_dialog.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// The users dialog saves once however often Save is tapped, and closes
/// with its own text fields still alive for the closing animation.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late AppDatabase db;
  late ProviderContainer container;
  late _GatedUsers users;
  bool? saved;

  setUp(() {
    saved = null;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        userRepositoryProvider.overrideWith(
          (ref) => users = _GatedUsers(
            UserRepository(
              ref.watch(appDatabaseProvider),
              () => ref.container.read(changeLoggerProvider),
            ),
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(
      () => container.read(currentUserServiceProvider).currentOrSystem(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => saved = await showDialog<bool>(
                context: context,
                builder: (_) => const UserEditDialog(),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<List<User>> rowsOf() => db.select(db.users).get();

  testWidgets('Save adds the user and the dialog closes cleanly', (
    tester,
  ) async {
    await open(tester);

    await tester.enterText(find.byType(TextField).first, 'invented_caver');
    await tester.tap(find.text(LocServ.inst.t('save')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(saved, isTrue);
    expect(find.byType(UserEditDialog), findsNothing);
    final rows = await tester.runAsync(rowsOf);
    expect(rows!.map((u) => u.username), contains('invented_caver'));
  });

  testWidgets('a double tap on Save saves once and shows no error', (
    tester,
  ) async {
    await open(tester);

    await tester.enterText(find.byType(TextField).first, 'invented_caver');
    // The first save is held until both taps are in.
    final gate = users.gate = Completer<void>();
    await tester.tap(find.text(LocServ.inst.t('save')));
    await tester.tap(find.text(LocServ.inst.t('save')));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.text(LocServ.inst.t('save')), warnIfMissed: false);
    gate.complete();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(users.adds, 1);
    expect(find.text(LocServ.inst.t('user_save_failed')), findsNothing);
    final rows = await tester.runAsync(rowsOf);
    expect(rows!.where((u) => u.username == 'invented_caver'), hasLength(1));
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('a new user cannot take the reserved name', (tester) async {
    await open(tester);

    await tester.enterText(find.byType(TextField).first, ' System ');
    await tester.tap(find.text(LocServ.inst.t('save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text(LocServ.inst.t('username_reserved')), findsOneWidget);
    expect(find.byType(UserEditDialog), findsOneWidget);
    final rows = await tester.runAsync(rowsOf);
    expect(rows!.where((u) => u.username.trim() == 'System'), isEmpty);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}

/// Counts the users added and can hold an add until the test lets it go.
class _GatedUsers implements IUserRepository {
  _GatedUsers(this._inner);

  final IUserRepository _inner;
  Completer<void>? gate;
  int adds = 0;

  @override
  Future<Uuid> addUser({
    Uuid? uuid,
    required String username,
    String? firstName,
    String? lastName,
    String? details,
    Uuid? authorUserUuid,
  }) async {
    if (gate case final held?) {
      adds++;
      await held.future;
    }
    return _inner.addUser(
      uuid: uuid,
      username: username,
      firstName: firstName,
      lastName: lastName,
      details: details,
      authorUserUuid: authorUserUuid,
    );
  }

  @override
  Future<Uuid> findOrAddSelfAuthored({
    required String username,
    String? firstName,
    String? details,
  }) => _inner.findOrAddSelfAuthored(
    username: username,
    firstName: firstName,
    details: details,
  );

  @override
  Future<void> updateUser(
    Uuid uuid, {
    required String username,
    String? firstName,
    String? lastName,
    String? details,
    required Uuid authorUserUuid,
  }) => _inner.updateUser(
    uuid,
    username: username,
    firstName: firstName,
    lastName: lastName,
    details: details,
    authorUserUuid: authorUserUuid,
  );

  @override
  Future<List<User>> getUsers() => _inner.getUsers();

  @override
  Stream<List<User>> watchUsers() => _inner.watchUsers();

  @override
  Future<User?> findByUuid(Uuid uuid) => _inner.findByUuid(uuid);

  @override
  Future<User?> findByUsername(String username) =>
      _inner.findByUsername(username);

  @override
  Future<void> softDeleteUser(Uuid uuid, {required Uuid authorUserUuid}) =>
      _inner.softDeleteUser(uuid, authorUserUuid: authorUserUuid);
}
