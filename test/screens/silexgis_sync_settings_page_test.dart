import 'dart:async';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/silexgis_sync_settings_page.dart';
import 'package:http/http.dart' as http;
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_registry.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';

import '../services/silexgis/scripted_client.dart';

/// The page renders in each of the states a caver can find it in — most of all
/// the one where no server is configured, which is the ordinary case and must
/// look like an invitation rather than a fault.
void main() {
  late AppDatabase db;
  late InMemoryRefreshTokenStore tokens;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tokens = InMemoryRefreshTokenStore();
  });
  tearDown(() => db.close());

  Future<void> pump(
    WidgetTester tester, {
    SilexgisProfile? profile,
    http.Client? server,
  }) async {
    container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        // The real one reaches for the platform keystore, which no test has.
        silexgisTokenStoreProvider.overrideWithValue(tokens),
        if (server != null)
          silexgisAuthRegistryProvider.overrideWithValue(
            SilexgisAuthRegistry(store: tokens, newClient: () => server),
          ),
      ],
    );
    addTearDown(container.dispose);

    if (profile != null) {
      await container.read(silexgisProfileRepositoryProvider).save(profile);
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SilexgisSyncSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The run card sits below the server's settings, past the first screen.
  Future<void> scrollToRun(WidgetTester tester) => tester.scrollUntilVisible(
    find.widgetWithText(FilledButton, 'silexgis_sync_now'),
    200,
    scrollable: find.byType(Scrollable).first,
  );

  testWidgets('with no server configured it invites rather than warns', (
    tester,
  ) async {
    await pump(tester);

    // A server profile is exactly as optional as an FTP one. Nothing here is a
    // failure, and nothing offers to sync.
    expect(find.text('silexgis_none_title'), findsOneWidget);
    expect(find.text('silexgis_add_server'), findsOneWidget);
    expect(find.text('silexgis_sync_now'), findsNothing);
  });

  testWidgets('a configured server with no selection cannot be synced yet', (
    tester,
  ) async {
    await pump(
      tester,
      profile: const SilexgisProfile(
        profileUuid: 'p-1',
        displayName: 'Clubul Speo Example',
        baseUrl: 'https://speo.example.org',
      ),
    );

    expect(find.text('Clubul Speo Example'), findsOneWidget);
    expect(find.text('silexgis_selection_none'), findsOneWidget);
    // Both run buttons are there and both are disabled: there is nothing to
    // sync until a caver chooses what this device carries.
    await scrollToRun(tester);
    final sync = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'silexgis_sync_now'),
    );
    expect(sync.onPressed, isNull);
    final fullRead = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'silexgis_full_read'),
    );
    expect(fullRead.onPressed, isNull);
  });

  testWidgets('with a selection chosen it offers to sync', (tester) async {
    await pump(
      tester,
      profile: const SilexgisProfile(
        profileUuid: 'p-1',
        displayName: 'Clubul Speo Example',
        baseUrl: 'https://speo.example.org',
        syncSetId: 'set-1',
      ),
    );

    // Off by default: a caver who picked the club's caves to carry would not
    // expect their own survey of an unrelated cave to be published.
    final toggle = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'silexgis_send_new_caves'),
    );
    await scrollToRun(tester);
    final sync = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'silexgis_sync_now'),
    );
    expect(sync.onPressed, isNotNull);
    expect(toggle.value, isFalse);
  });

  testWidgets('says what the installation offered on the last run', (
    tester,
  ) async {
    await pump(
      tester,
      profile: const SilexgisProfile(
        profileUuid: 'p-1',
        displayName: 'Clubul Speo Example',
        baseUrl: 'https://speo.example.org',
        syncSetId: 'set-1',
        servedFeatures: <String>['trips'],
      ),
    );

    await tester.scrollUntilVisible(
      find.text('silexgis_part_people'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('silexgis_parts_title'), findsOneWidget);
    expect(find.text('silexgis_part_trips'), findsOneWidget);
  });

  testWidgets('forgetting a server asks first, and says what it keeps', (
    tester,
  ) async {
    await pump(
      tester,
      profile: const SilexgisProfile(
        profileUuid: 'p-1',
        displayName: 'Clubul Speo Example',
        baseUrl: 'https://speo.example.org',
      ),
    );

    await tester.tap(find.text('silexgis_forget'));
    await tester.pumpAndSettle();

    expect(find.text('silexgis_forget_title'), findsOneWidget);
    // The caver's caves stay on the device; what goes is the stored sign-in
    // and this device's memory of the conversation.
    expect(find.text('silexgis_forget_body'), findsOneWidget);
  });

  testWidgets('while Forget is removing the server, no sync can start', (
    tester,
  ) async {
    final held = tokens = _HeldTokenStore();
    await held.write('p-1', 'refresh-token');
    await pump(
      tester,
      profile: const SilexgisProfile(
        profileUuid: 'p-1',
        displayName: 'Clubul Speo Example',
        baseUrl: 'https://speo.example.org',
        syncSetId: 'set-1',
      ),
    );
    final release = held.holdDelete = Completer<void>();

    await tester.tap(find.text('silexgis_forget'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, 'silexgis_forget_confirm'),
    );
    await tester.pump();
    await tester.pump();

    await scrollToRun(tester);
    final sync = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'silexgis_sync_now'),
    );
    expect(sync.onPressed, isNull);

    release.complete();
    await tester.pumpAndSettle();
    expect(find.text('silexgis_none_title'), findsOneWidget);
  });

  group('editing the server', () {
    const signedIn = SilexgisProfile(
      profileUuid: 'p-1',
      displayName: 'Clubul Speo Example',
      baseUrl: 'https://speo.example.org',
      accountEmail: 'caver@example.org',
      syncSetId: 'set-1',
    );

    Future<void> pumpSignedIn(WidgetTester tester) async {
      await pump(tester, profile: signedIn);
      await tokens.write('p-1', 'refresh-token');
    }

    Future<void> edit(
      WidgetTester tester, {
      String? name,
      String? address,
    }) async {
      await tester.tap(find.byTooltip('edit'));
      await tester.pumpAndSettle();
      if (name != null) {
        await tester.enterText(
          find.widgetWithText(TextField, 'silexgis_server_name'),
          name,
        );
      }
      if (address != null) {
        await tester.enterText(
          find.widgetWithText(TextField, 'silexgis_server_url'),
          address,
        );
      }
      await tester.tap(find.widgetWithText(FilledButton, 'save'));
      await tester.pumpAndSettle();
    }

    Future<SilexgisProfile> stored() async =>
        (await container.read(silexgisProfileRepositoryProvider).find('p-1'))!;

    testWidgets('another address asks first, and cancelling changes nothing', (
      tester,
    ) async {
      await pumpSignedIn(tester);

      await edit(tester, address: 'https://test.example.org');
      expect(find.text('silexgis_server_change_title'), findsOneWidget);
      expect(find.text('silexgis_server_change_body'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'cancel'));
      await tester.pumpAndSettle();

      expect(await tokens.read('p-1'), 'refresh-token');
      expect((await stored()).baseUrl, 'https://speo.example.org');
      expect((await stored()).syncSetId, 'set-1');
    });

    testWidgets('confirming another address signs the profile out', (
      tester,
    ) async {
      await pumpSignedIn(tester);

      await edit(tester, address: 'https://test.example.org/');
      await tester.tap(
        find.widgetWithText(FilledButton, 'silexgis_server_change_confirm'),
      );
      await tester.pumpAndSettle();

      expect(await tokens.read('p-1'), isNull);
      final profile = await stored();
      expect(profile.baseUrl, 'https://test.example.org');
      expect(profile.syncSetId, isNull);
      expect(find.text('silexgis_selection_none'), findsOneWidget);
    });

    testWidgets('renaming does not ask, and keeps the sign-in', (tester) async {
      await pumpSignedIn(tester);

      await edit(tester, name: 'Renamed', address: 'https://speo.example.org/');

      expect(find.text('silexgis_server_change_title'), findsNothing);
      expect(await tokens.read('p-1'), 'refresh-token');
      final profile = await stored();
      expect(profile.displayName, 'Renamed');
      expect(profile.syncSetId, 'set-1');
    });

    testWidgets('the same server in capitals and on its default port does not '
        'ask, and keeps the sign-in', (tester) async {
      await pumpSignedIn(tester);

      await edit(tester, address: 'HTTPS://SPEO.Example.ORG:443/');

      expect(find.text('silexgis_server_change_title'), findsNothing);
      expect(await tokens.read('p-1'), 'refresh-token');
      expect((await stored()).syncSetId, 'set-1');
    });

    testWidgets('a plain http address is refused and the dialog stays open', (
      tester,
    ) async {
      await pumpSignedIn(tester);

      await edit(tester, address: 'http://speo.example.org');

      expect(find.text('silexgis_url_not_https'), findsOneWidget);
      expect(find.text('silexgis_server_change_title'), findsNothing);
      expect(await tokens.read('p-1'), 'refresh-token');
      expect((await stored()).baseUrl, 'https://speo.example.org');
    });
  });

  testWidgets(
    'while a sync runs, nothing that changes the server or its sign-in is '
    'offered',
    (tester) async {
      // The run holds the profile it started with and keeps writing its
      // credential and state under it.
      final held = tokens = _HeldTokenStore();
      await held.write('p-1', 'refresh-token');
      await pump(
        tester,
        profile: const SilexgisProfile(
          profileUuid: 'p-1',
          displayName: 'Clubul Speo Example',
          baseUrl: 'https://speo.example.org',
          accountEmail: 'caver@example.org',
          syncSetId: 'set-1',
        ),
      );

      // The run stops at signing in until the keystore answers.
      final release = held.hold = Completer<void>();
      await scrollToRun(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'silexgis_sync_now'));
      await tester.pump();
      await tester.pump();

      void expectOffered({required bool offered}) {
        final matcher = offered ? isNotNull : isNull;
        expect(
          tester
              .widget<TextButton>(
                find.widgetWithText(TextButton, 'silexgis_sign_in'),
              )
              .onPressed,
          matcher,
        );
        expect(
          tester
              .widget<TextButton>(
                find.widgetWithText(TextButton, 'silexgis_forget'),
              )
              .onPressed,
          matcher,
        );
        expect(
          tester
              .widget<IconButton>(
                find.ancestor(
                  of: find.byIcon(Icons.edit_outlined),
                  matching: find.byType(IconButton),
                ),
              )
              .onPressed,
          matcher,
        );
        expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'choose'))
              .onPressed,
          matcher,
        );
        for (final label in <String>[
          'silexgis_send_new_caves',
          'silexgis_files_send',
        ]) {
          expect(
            tester
                .widget<SwitchListTile>(
                  find.widgetWithText(SwitchListTile, label),
                )
                .onChanged,
            matcher,
            reason: label,
          );
        }
      }

      await tester.scrollUntilVisible(
        find.text('silexgis_forget'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      expectOffered(offered: false);
      // Greyed-out controls alone read as broken; each card says they come
      // back once the run ends.
      expect(
        find.text('silexgis_available_after_sync'),
        findsAtLeastNWidgets(2),
      );

      release.complete();
      await tester.pumpAndSettle();
      expectOffered(offered: true);
      expect(find.text('silexgis_available_after_sync'), findsNothing);
    },
  );

  group('a page opened before a run it did not start', () {
    const before = SilexgisProfile(
      profileUuid: 'p-1',
      displayName: 'Clubul Speo Example',
      baseUrl: 'https://speo.example.org',
      accountEmail: 'caver@example.org',
      syncSetId: 'set-1',
    );
    // What a run records in the profile: the parts the installation served,
    // and a remembered answer to the mobile-data question.
    final recorded = before.copyWith(
      servedFeatures: <String>['trips'],
      asksBeforeMobileData: false,
    );

    Future<SilexgisProfile> stored() async =>
        (await container.read(silexgisProfileRepositoryProvider).find('p-1'))!;

    void expectRecordedKept(SilexgisProfile profile) {
      expect(profile.servedFeatures, <String>['trips']);
      expect(profile.asksBeforeMobileData, isFalse);
    }

    testWidgets('changes one setting without undoing what the run recorded', (
      tester,
    ) async {
      await pump(tester, profile: before);
      await container.read(silexgisProfileRepositoryProvider).save(recorded);

      await tester.tap(
        find.widgetWithText(SwitchListTile, 'silexgis_send_new_caves'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(SwitchListTile, 'silexgis_files_wifi_only'),
      );
      await tester.pumpAndSettle();

      final profile = await stored();
      expect(profile.uploadsNewRoots, isTrue);
      expect(profile.filesOnlyOverWifi, !before.filesOnlyOverWifi);
      expectRecordedKept(profile);
    });

    testWidgets('renames the server without undoing what the run recorded', (
      tester,
    ) async {
      await pump(tester, profile: before);
      await container.read(silexgisProfileRepositoryProvider).save(recorded);

      await tester.tap(find.byTooltip('edit'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'silexgis_server_name'),
        'Renamed',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'save'));
      await tester.pumpAndSettle();

      final profile = await stored();
      expect(profile.displayName, 'Renamed');
      expectRecordedKept(profile);
    });

    testWidgets('reads the profile again once that run ends', (tester) async {
      final held = tokens = _HeldTokenStore();
      await held.write('p-1', 'refresh-token');
      await pump(tester, profile: before);
      final release = held.hold = Completer<void>();
      final run = container.read(silexgisSyncControllerProvider).syncDefault();
      await tester.pump();

      await container.read(silexgisProfileRepositoryProvider).save(recorded);
      release.complete();
      await tester.runAsync(() => run);
      await tester.pumpAndSettle();

      final ask = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'silexgis_files_ask'),
      );
      expect(ask.value, isFalse);
    });
  });

  group('signing in', () {
    const signedIn = SilexgisProfile(
      profileUuid: 'p-1',
      displayName: 'Clubul Speo Example',
      baseUrl: 'https://speo.example.org',
      accountEmail: 'caver@example.org',
      syncSetId: 'set-1',
    );
    const halfSignedIn = 'Identity.TwoFactorUserId=half-1';

    ScriptedResponse loginRefused(String code) => ScriptedResponse(
      path: SilexgisContract.loginPath,
      status: 401,
      body:
          '{"title":"Unauthorized","status":401,"detail":"Refused.",'
          '"methods":["authenticator"],"preferredMethod":"authenticator",'
          '"recoveryAccepted":true,"code":"$code"}',
      headers: <String, String>{
        'content-type': 'application/problem+json',
        if (code == 'auth.mfa_required')
          'set-cookie': '$halfSignedIn; path=/; httponly',
      },
    );

    List<ScriptedResponse> granted() => <ScriptedResponse>[
      ScriptedResponse.json(
        path: SilexgisContract.loginPath,
        json: <String, Object?>{'email': 'caver@example.org'},
        headers: <String, String>{
          'set-cookie': 'silexgis.session=session-1; path=/; httponly',
        },
      ),
      ScriptedResponse(
        path: SilexgisContract.authorizePath,
        status: 302,
        headersFor: (request) => <String, String>{
          'location':
              '${SilexgisAuthService.redirectUri}?code=THE-CODE'
              '&state=${request.url.queryParameters['state']}',
        },
      ),
      ScriptedResponse.json(
        path: SilexgisContract.tokenPath,
        json: <String, Object?>{
          'access_token': 'access-1',
          'token_type': 'Bearer',
          'expires_in': 900,
          'scope': 'openid profile email roles offline_access',
          'refresh_token': 'refresh-new',
        },
      ),
    ];

    Future<void> signInAs(WidgetTester tester, {String? email}) async {
      await tester.tap(find.widgetWithText(TextButton, 'silexgis_sign_in'));
      await tester.pumpAndSettle();
      if (email != null) {
        await tester.enterText(find.widgetWithText(TextField, 'email'), email);
      }
      await tester.enterText(
        find.widgetWithText(TextField, 'password'),
        'secret',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'silexgis_sign_in'));
      await tester.pumpAndSettle();
    }

    Future<void> enterCode(WidgetTester tester, String code) async {
      await tester.enterText(
        find.widgetWithText(TextField, 'silexgis_code'),
        code,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'ok'));
      await tester.pumpAndSettle();
    }

    testWidgets('a mistyped two-factor code is asked for again, without the '
        'password', (tester) async {
      final server = ScriptedClient(<ScriptedResponse>[
        loginRefused('auth.mfa_required'),
        loginRefused('auth.mfa_invalid'),
        ...granted(),
      ]);
      await pump(tester, profile: signedIn, server: server);

      await signInAs(tester);
      expect(find.text('silexgis_two_factor'), findsOneWidget);
      expect(find.text('silexgis_code_refused'), findsNothing);
      await enterCode(tester, '111111');

      // The half-finished sign-in is still open; only the code was wrong.
      expect(find.text('silexgis_two_factor'), findsOneWidget);
      expect(find.text('silexgis_code_refused'), findsOneWidget);
      await enterCode(tester, '222222');

      expect(find.text('silexgis_two_factor'), findsNothing);
      expect(server.isExhausted, isTrue);
      final logins = server.sent
          .where((r) => r.url.path == SilexgisContract.loginPath)
          .toList();
      expect(logins, hasLength(3));
      expect(logins.last.jsonBody['twoFactorCode'], '222222');
      expect(logins.last.headers['Cookie'], halfSignedIn);
      expect(await tokens.read('p-1'), 'refresh-new');
    });

    testWidgets('cancelling the repeated code dialog stops the sign-in', (
      tester,
    ) async {
      await tokens.write('p-1', 'refresh-old');
      final server = ScriptedClient(<ScriptedResponse>[
        loginRefused('auth.mfa_required'),
        loginRefused('auth.mfa_invalid'),
      ]);
      await pump(tester, profile: signedIn, server: server);

      await signInAs(tester);
      await enterCode(tester, '111111');
      await tester.tap(find.widgetWithText(TextButton, 'cancel'));
      await tester.pumpAndSettle();

      expect(find.text('silexgis_two_factor'), findsNothing);
      expect(server.isExhausted, isTrue);
      expect(await tokens.read('p-1'), 'refresh-old');
    });

    Future<SilexgisProfile> stored() async =>
        (await container.read(silexgisProfileRepositoryProvider).find('p-1'))!;

    testWidgets('another account asks first, then drops the earlier '
        'account\'s selection', (tester) async {
      final server = ScriptedClient(granted());
      await pump(tester, profile: signedIn, server: server);

      await signInAs(tester, email: 'other@example.org');
      expect(find.text('silexgis_account_change_title'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(FilledButton, 'silexgis_account_change_confirm'),
      );
      await tester.pumpAndSettle();

      expect(server.isExhausted, isTrue);
      final profile = await stored();
      expect(profile.accountEmail, 'other@example.org');
      expect(profile.syncSetId, isNull);
      expect(find.text('silexgis_selection_none'), findsOneWidget);
    });

    testWidgets('cancelling the question about another account sends '
        'nothing and changes nothing', (tester) async {
      await tokens.write('p-1', 'refresh-old');
      final server = ScriptedClient(<ScriptedResponse>[]);
      await pump(tester, profile: signedIn, server: server);

      await signInAs(tester, email: 'other@example.org');
      await tester.tap(find.widgetWithText(TextButton, 'cancel'));
      await tester.pumpAndSettle();

      expect(server.sent, isEmpty);
      expect(await tokens.read('p-1'), 'refresh-old');
      final profile = await stored();
      expect(profile.accountEmail, 'caver@example.org');
      expect(profile.syncSetId, 'set-1');
    });

    testWidgets('the same account again does not ask, and keeps the '
        'selection', (tester) async {
      final server = ScriptedClient(granted());
      await pump(tester, profile: signedIn, server: server);

      await signInAs(tester, email: 'Caver@Example.org');

      expect(find.text('silexgis_account_change_title'), findsNothing);
      expect(server.isExhausted, isTrue);
      expect((await stored()).syncSetId, 'set-1');
    });
  });

  testWidgets('a stored plain http address says it has to be corrected', (
    tester,
  ) async {
    await pump(
      tester,
      profile: const SilexgisProfile(
        profileUuid: 'p-1',
        displayName: 'Clubul Speo Example',
        baseUrl: 'http://speo.example.org',
      ),
    );

    expect(find.text('silexgis_url_needs_fixing'), findsOneWidget);
  });
}

/// A keystore that keeps every read waiting while [hold] is open.
class _HeldTokenStore extends InMemoryRefreshTokenStore {
  Completer<void>? hold;

  /// Holds every delete until completed.
  Completer<void>? holdDelete;

  @override
  Future<String?> read(String profileUuid) async {
    await hold?.future;
    return super.read(profileUuid);
  }

  @override
  Future<void> delete(String profileUuid) async {
    await holdDelete?.future;
    return super.delete(profileUuid);
  }
}
