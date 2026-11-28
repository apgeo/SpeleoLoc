import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/user_repository.dart';

/// Wraps a real config repo but slows `readString` so the initialize() race
/// is observable in a deterministic way.
class _SlowConfigRepo implements IConfigurationRepository {
  _SlowConfigRepo(this._inner, this._delay);
  final IConfigurationRepository _inner;
  final Duration _delay;

  @override
  Future<String?> readString(String key) async {
    await Future<void>.delayed(_delay);
    return _inner.readString(key);
  }

  @override
  Future<void> writeString(String key, String value, {bool isSynced = false}) =>
      _inner.writeString(key, value, isSynced: isSynced);
  @override
  Future<Map<String, dynamic>> readJson(
    String key, {
    Map<String, dynamic> Function()? defaults,
  }) => _inner.readJson(key, defaults: defaults);
  @override
  Future<void> writeJson(
    String key,
    Map<String, dynamic> value, {
    bool isSynced = false,
  }) => _inner.writeJson(key, value, isSynced: isSynced);
  @override
  Future<void> delete(String key) => _inner.delete(key);
  @override
  Future<List<Configuration>> getAllRows() => _inner.getAllRows();
  @override
  Future<void> replaceRow(Configuration row) => _inner.replaceRow(row);
  @override
  Future<void> insertRow(ConfigurationsCompanion companion) =>
      _inner.insertRow(companion);
}

/// Fails its first read, as a database that could not open yet does.
class _FailingOnceConfigRepo extends _SlowConfigRepo {
  _FailingOnceConfigRepo(IConfigurationRepository inner)
    : super(inner, Duration.zero);
  bool _failed = false;

  @override
  Future<String?> readString(String key) async {
    if (!_failed) {
      _failed = true;
      throw const FileSystemException('invented: storage not ready');
    }
    return super.readString(key);
  }
}

class _CountingUsers extends UserRepository {
  _CountingUsers(super.db, super.logger);

  int lookups = 0;

  @override
  Future<Uuid> findOrAddSelfAuthored({
    required String username,
    String? firstName,
    String? details,
  }) {
    lookups++;
    return super.findOrAddSelfAuthored(
      username: username,
      firstName: firstName,
      details: details,
    );
  }
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  CurrentUserService build(IConfigurationRepository configs) {
    late ChangeLogger loggerRef;
    final users = UserRepository(db, () => loggerRef);
    final svc = CurrentUserService(db, users, configs);
    loggerRef = ChangeLogger(db, svc);
    return svc;
  }

  test(
    'awaiting a concurrent initialize() observes the loaded state',
    () async {
      final svc = build(
        _SlowConfigRepo(
          ConfigurationRepository(db),
          const Duration(milliseconds: 40),
        ),
      );
      // Kick off init fire-and-forget (as the provider does), then await a
      // second call. Pre-fix the second call returned immediately — the
      // `_initialized` flag was set before the first await — leaving the
      // notifiers null. Now both share one cached future.
      final firstUnawaited = svc.initialize();
      await svc.initialize();
      expect(svc.deviceUuid.value, isNotNull);
      await firstUnawaited;
    },
  );

  test('initialize() is idempotent and creates one device_uuid', () async {
    final svc = build(ConfigurationRepository(db));
    await svc.initialize();
    final first = svc.deviceUuid.value;
    expect(first, isNotNull);
    await svc.initialize();
    expect(svc.deviceUuid.value, first);
    final rows = await (db.select(
      db.configurations,
    )..where((c) => c.title.equals('device_uuid'))).get();
    expect(rows, hasLength(1));
  });

  test('initialize() can be retried after it failed', () async {
    // A start that failed offers Retry, which must not get the same cached
    // failure back.
    final svc = build(_FailingOnceConfigRepo(ConfigurationRepository(db)));
    await expectLater(svc.initialize(), throwsA(isA<FileSystemException>()));

    await svc.initialize();

    expect(svc.deviceUuid.value, isNotNull);
  });

  test('concurrent currentOrSystem() calls create and select one system '
      'user', () async {
    final svc = build(ConfigurationRepository(db));
    await svc.initialize();

    final ids = await Future.wait([
      for (var i = 0; i < 5; i++) svc.currentOrSystem(),
    ]);

    expect(ids.toSet(), hasLength(1));
    expect(svc.currentUserUuid.value, ids.first);
    final rows =
        await (db.select(db.users)..where(
              (u) => u.username.equals(CurrentUserService.systemUsername),
            ))
            .get();
    expect(rows.map((u) => u.uuid), [ids.first]);
  });

  test('currentOrSystem() selects the system user again after the selection '
      'was cleared, without creating another', () async {
    final svc = build(ConfigurationRepository(db));
    await svc.initialize();
    final first = await svc.currentOrSystem();

    await svc.clearCurrentUser();
    final second = await svc.currentOrSystem();

    expect(second, first);
    expect(await db.select(db.users).get(), hasLength(1));
  });

  test('currentOrSystem() inside a transaction does not wait on a caller '
      'outside it', () async {
    // The outside call's statements queue behind the open transaction. If
    // the call inside it waited on that same lookup, the transaction could
    // never finish and the database would hang.
    final svc = build(ConfigurationRepository(db));
    await svc.initialize();
    final txOpen = Completer<void>();
    final outsideStarted = Completer<void>();

    final inside = db.transaction(() async {
      await db.customSelect('SELECT 1').get();
      txOpen.complete();
      await outsideStarted.future;
      return svc.currentOrSystem();
    });
    await txOpen.future;
    final outside = svc.currentOrSystem();
    outsideStarted.complete();

    final insideId = await inside.timeout(const Duration(seconds: 5));
    final outsideId = await outside.timeout(const Duration(seconds: 5));

    expect(outsideId, insideId);
    final rows =
        await (db.select(db.users)..where(
              (u) => u.username.equals(CurrentUserService.systemUsername),
            ))
            .get();
    expect(rows.map((u) => u.uuid), [insideId]);
  });

  test('a caller outside a transaction that rolls back is not handed the '
      'system user created inside it', () async {
    final svc = build(ConfigurationRepository(db));
    await svc.initialize();
    final insideStarted = Completer<void>();
    final outsideStarted = Completer<void>();

    final inside = db.transaction(() async {
      await db.customSelect('SELECT 1').get();
      final selection = svc.currentOrSystem();
      insideStarted.complete();
      await outsideStarted.future;
      await selection;
      throw StateError('invented: roll back');
    });
    await insideStarted.future;
    final outside = svc.currentOrSystem();
    outsideStarted.complete();

    await expectLater(
      inside.timeout(const Duration(seconds: 5)),
      throwsA(isA<StateError>()),
    );
    final outsideId = await outside.timeout(const Duration(seconds: 5));

    final rows = await db.select(db.users).get();
    expect(rows.map((u) => u.uuid), [outsideId]);
    expect(svc.currentUserUuid.value, outsideId);
  });

  test('a system user selected inside a transaction that rolls back is not '
      'handed out afterwards', () async {
    final svc = build(ConfigurationRepository(db));
    await svc.initialize();
    Uuid? insideId;

    await expectLater(
      db.transaction(() async {
        insideId = await svc.currentOrSystem();
        throw StateError('invented: roll back');
      }),
      throwsA(isA<StateError>()),
    );
    final afterId = await svc.currentOrSystem();

    expect(insideId, isNotNull);
    expect(afterId, isNot(insideId));
    final rows = await db.select(db.users).get();
    expect(rows.map((u) => u.uuid), [afterId]);
  });

  test('with nobody selected, writes after a rolled-back first write are '
      'stamped with a user that exists', () async {
    final svc = build(ConfigurationRepository(db));
    await svc.initialize();
    final caves = CaveRepository(db, svc, ChangeLogger(db, svc));

    await expectLater(
      db.transaction(() async {
        await caves.addCave('Invented cave');
        throw StateError('invented: roll back');
      }),
      throwsA(isA<StateError>()),
    );
    final cave = await caves.addCave('Invented cave');

    final row = (await db.select(db.caves).get()).single;
    expect(row.uuid, cave);
    final users = await db.select(db.users).get();
    expect(users.map((u) => u.uuid), [row.createdByUserUuid]);
  });

  test('a selection made inside a transaction that rolls back leaves the '
      'committed one in place', () async {
    final svc = build(ConfigurationRepository(db));
    final users = UserRepository(db, () => ChangeLogger(db, svc));
    await svc.initialize();
    final kept = await users.addUser(username: 'invented-ana');
    final dropped = await users.addUser(username: 'invented-ion');
    await svc.setCurrentUser(kept);

    await expectLater(
      db.transaction(() async {
        await svc.setCurrentUser(dropped);
        expect(await svc.currentOrSystem(), dropped);
        throw StateError('invented: roll back');
      }),
      throwsA(isA<StateError>()),
    );

    expect(await svc.currentOrSystem(), kept);
    expect(svc.currentUserUuid.value, kept);
  });

  test('a selection made inside a transaction is published once it commits, '
      'and the writes inside it are attributed to it', () async {
    final svc = build(ConfigurationRepository(db));
    await svc.initialize();
    final logger = ChangeLogger(db, svc);
    final published = <Uuid?>[];
    svc.currentUserUuid.addListener(
      () => published.add(svc.currentUserUuid.value),
    );

    final insideId = await db.transaction(() async {
      final id = await svc.currentOrSystem();
      expect(await svc.currentOrSystem(), id);
      expect(published, isEmpty);
      await logger.logInsert('caves', Uuid.v7());
      return id;
    });

    expect(await svc.currentOrSystem(), insideId);
    await pumpEventQueue();
    expect(svc.currentUserUuid.value, insideId);
    expect(published, [insideId]);
    final log = await db.select(db.changeLog).get();
    expect(log.single.changedByUserUuid, insideId);
  });

  test(
    'a savepoint nested in the transaction that chose the user sees it',
    () async {
      late ChangeLogger loggerRef;
      final users = _CountingUsers(db, () => loggerRef);
      final svc = CurrentUserService(db, users, ConfigurationRepository(db));
      loggerRef = ChangeLogger(db, svc);
      await svc.initialize();

      final ids = await db.transaction(() async {
        final first = await svc.currentOrSystem();
        // A repository write opens a savepoint, which drift runs on an engine
        // of its own; it must not create and select the system user again.
        final nested = await db.transaction(() => svc.currentOrSystem());
        return (first, nested);
      });

      expect(ids.$2, ids.$1);
      expect(users.lookups, 1);
      final systemUsers = await (db.select(
        db.users,
      )..where((u) => u.username.equals('system'))).get();
      expect(systemUsers, hasLength(1));
      await pumpEventQueue();
      expect(svc.currentUserUuid.value, ids.$1);
    },
  );

  test('"system" is reserved whatever its case or surrounding blanks', () {
    for (final name in ['system', 'System', ' SYSTEM ', 'sYsTeM']) {
      expect(CurrentUserService.isReservedUsername(name), isTrue, reason: name);
    }
    for (final name in ['systems', 'sys tem', 'ana', '']) {
      expect(
        CurrentUserService.isReservedUsername(name),
        isFalse,
        reason: name,
      );
    }
  });
}
