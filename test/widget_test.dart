import 'package:drift/native.dart';
import 'package:speleoloc/material.dart'
    show MaterialLocalizations, Scaffold, Theme, ThemeMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:speleoloc/app.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/screens/user_setup/user_setup_page.dart';
import 'package:speleoloc/services/beacon/beacon_alert_notifier.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/state/theme_mode_notifier.dart';
import 'package:speleoloc/utils/deep_link_handler.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/localization.dart';

void main() {
  Future<ProviderContainer> bootContainer({
    List<Override> overrides = const [],
  }) async {
    // Mirror main()'s composition root: a ProviderContainer shared with the
    // widget tree AND registered as the legacy rootContainer (HomePage still
    // reaches repositories through service_locator.dart during the DI
    // migration). Back it with an in-memory database so the test is
    // hermetic — no path_provider platform channel involved.
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db), ...overrides],
    );
    addTearDown(container.dispose);
    initRootContainer(container);

    // The home screen's product tour schedules a delayed auto-start timer
    // that would trip flutter_test's pending-timer guard; disable it the
    // same way the settings screen does.
    await SettingsHelper.saveStringConfig('tour_auto_disabled', 'true');
    return container;
  }

  Future<void> unmount(WidgetTester tester) async {
    // Unmount the app and flush drift's zero-duration stream-close timers
    // (created in HomePage.dispose) before the pending-timer guard runs.
    // The pump needs an explicit duration: pump() without one only flushes
    // microtasks and never elapses the fake clock, leaving those timers
    // pending.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('App boots and shows home shell', (WidgetTester tester) async {
    final container = await bootContainer();
    // With a user chosen, start-up has nothing to ask.
    await container
        .read(currentUserResolverProvider)
        .createAndChoose(username: 'tester');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SpeleoLocApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(appName), findsOneWidget);
    expect(find.byType(UserSetupPage), findsNothing);
    await unmount(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('a fresh install asks who is using the app', (
    WidgetTester tester,
  ) async {
    final container = await bootContainer();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SpeleoLocApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(UserSetupPage), findsOneWidget);
    await unmount(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('the chosen app language reaches the framework widgets', (
    WidgetTester tester,
  ) async {
    addTearDown(() => LocServ.inst.setLocale(BuildConfig.defaultLocale));
    final container = await bootContainer();
    await container
        .read(currentUserResolverProvider)
        .createAndChoose(username: 'tester');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SpeleoLocApp(),
      ),
    );
    await tester.pumpAndSettle();

    String backTooltip() => MaterialLocalizations.of(
      tester.element(find.byType(Scaffold).first),
    ).backButtonTooltip;

    // The test device itself reports English.
    await tester.runAsync(() => LocServ.inst.setLocale('ro'));
    await tester.pumpAndSettle();
    expect(backTooltip(), 'Înapoi');

    await tester.runAsync(() => LocServ.inst.setLocale('en'));
    await tester.pumpAndSettle();
    expect(backTooltip(), 'Back');
    await unmount(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('the theme setting switches the whole app between light and '
      'dark, and follows the system when asked', (WidgetTester tester) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final container = await bootContainer();
    await container
        .read(currentUserResolverProvider)
        .createAndChoose(username: 'tester');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SpeleoLocApp(),
      ),
    );
    await tester.pumpAndSettle();

    Brightness shown() =>
        Theme.of(tester.element(find.byType(Scaffold).first)).brightness;
    Future<void> choose(ThemeMode mode) async {
      await tester.runAsync(
        () => container.read(themeModeProvider.notifier).set(mode),
      );
      await tester.pumpAndSettle();
    }

    // Nothing chosen yet: light, even on a device that is dark.
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(shown(), Brightness.light);

    await choose(ThemeMode.dark);
    expect(shown(), Brightness.dark);
    final stored = await tester.runAsync(
      () => container
          .read(configurationRepositoryProvider)
          .readString(ConfigKey.themeMode),
    );
    expect(stored, 'dark');

    await choose(ThemeMode.system);
    expect(shown(), Brightness.dark);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(shown(), Brightness.light);

    await choose(ThemeMode.light);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(shown(), Brightness.light);
    await unmount(tester);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('the app drives the one detection service, detection alert '
      'notifier and deep link handler their providers hold', (
    WidgetTester tester,
  ) async {
    final alerts = _RecordingAlerts();
    final detection = _RecordingDetection(alerts);
    final links = _RecordingLinks();
    final container = await bootContainer(
      overrides: [
        beaconAlertNotifierProvider.overrideWithValue(alerts),
        beaconDetectionServiceProvider.overrideWithValue(detection),
        deepLinkHandlerProvider.overrideWithValue(links),
      ],
    );
    await container
        .read(currentUserResolverProvider)
        .createAndChoose(username: 'tester');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SpeleoLocApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(alerts.launchChecked, isTrue);
    expect(links.calls, ['init', 'initial link']);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(detection.lifecycle, [
      AppLifecycleState.paused,
      AppLifecycleState.resumed,
    ]);
    // QR scans and the 3D viewer read the place it last located.
    expect(
      identical(
        container.read(lastLocatedPlaceProvider),
        detection.lastLocated,
      ),
      isTrue,
    );

    await unmount(tester);
    expect(detection.stopped, isTrue);
    expect(links.calls.last, 'dispose');
  }, timeout: const Timeout(Duration(minutes: 2)));
}

/// Records what the app asks of detection instead of scanning.
class _RecordingDetection extends BeaconDetectionService {
  _RecordingDetection(BeaconAlertNotifier alerts) : super(alerts: alerts);

  final lifecycle = <AppLifecycleState>[];
  bool stopped = false;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async => stopped = true;

  @override
  void onLifecycle(AppLifecycleState state) => lifecycle.add(state);
}

/// Records the app's cold-start check instead of asking the plugin.
class _RecordingAlerts extends BeaconAlertNotifier {
  bool launchChecked = false;

  @override
  Future<void> handleLaunchFromNotification() async => launchChecked = true;
}

/// Records the app's calls instead of listening on the platform channel.
class _RecordingLinks extends DeepLinkHandler {
  _RecordingLinks() : super.withResolver((_, _) async {});

  final calls = <String>[];

  @override
  void init(GlobalKey<NavigatorState> navigatorKey) => calls.add('init');

  @override
  Future<void> handleInitialLink() async => calls.add('initial link');

  @override
  void dispose() => calls.add('dispose');
}
