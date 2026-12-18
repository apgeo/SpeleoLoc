import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/viewers/sound_file_viewer.dart';
import 'package:speleoloc/utils/localization.dart';

const _channel = MethodChannel('simform_audio_waveforms_plugin/methods');

/// Stands in for the native side of `audio_waveforms`: records the calls the
/// viewer makes and can report the end of playback, as the platform does.
class _FakeNativePlayer {
  _FakeNativePlayer({this.failPrepare = false});

  final bool failPrepare;
  final calls = <String>[];
  String? playerKey;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call.method);
          final args = call.arguments;
          if (args is Map && args['playerKey'] is String) {
            playerKey = args['playerKey'] as String;
          }
          return switch (call.method) {
            'preparePlayer' when failPrepare => throw PlatformException(
              code: 'prepare',
              message: 'cannot open',
            ),
            'getDuration' => 1000,
            'extractWaveformData' => <double>[],
            _ => true,
          };
        });
  }

  void uninstall() => TestDefaultBinaryMessengerBinding
      .instance
      .defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, null);

  /// The platform's "finished playing" callback, paused at the end (the
  /// finish mode the viewer asks for).
  Future<void> finishPlaying() async {
    final message = const StandardMethodCodec().encodeMethodCall(
      MethodCall('onDidFinishPlayingAudio', {
        'playerKey': playerKey,
        'finishType': 1,
      }),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(_channel.name, message, (_) {});
  }

  int count(String method) => calls.where((c) => c == method).length;
}

DocumentationFile _doc() => DocumentationFile(
  uuid: Uuid.v7(),
  title: 'Invented recording',
  fileName: 'documentation_files/invented.wav',
  fileSize: 1,
  fileType: 'audio',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('a recording that cannot be opened shows a message', (
    tester,
  ) async {
    // The player's native side refuses the file, as it does for a damaged
    // recording.
    final native = _FakeNativePlayer(failPrepare: true)..install();
    addTearDown(native.uninstall);

    await tester.pumpWidget(
      MaterialApp(
        home: SoundFileViewer(
          file: File('/nonexistent/invented.wav'),
          doc: _doc(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text(LocServ.inst.t('sound_playback_failed')), findsOneWidget);
  });

  testWidgets('opens as a page of its own, titled with the recording', (
    tester,
  ) async {
    final native = _FakeNativePlayer()..install();
    addTearDown(native.uninstall);

    // Pushed straight onto the navigator, as the documents list does, with
    // no Scaffold or Material of the caller's around it.
    await tester.pumpWidget(
      MaterialApp(
        home: SoundFileViewer(
          file: File('/nonexistent/invented.wav'),
          doc: _doc(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Invented recording'),
      ),
      findsOneWidget,
    );
    expect(find.byType(Scaffold), findsOneWidget);
  });

  testWidgets('closing stops its own player, not every player in the app', (
    tester,
  ) async {
    final native = _FakeNativePlayer()..install();
    addTearDown(native.uninstall);
    await tester.pumpWidget(
      MaterialApp(
        home: SoundFileViewer(
          file: File('/nonexistent/invented.wav'),
          doc: _doc(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(milliseconds: 100));

    expect(native.count('stopAllPlayers'), 0);
    expect(native.count('stopPlayer'), 1);
  });

  group('a playing recording', () {
    late _FakeNativePlayer native;
    final navigatorKey = GlobalKey<NavigatorState>();

    setUp(() => native = _FakeNativePlayer()..install());
    tearDown(() => native.uninstall());

    Future<void> openViewer(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: SoundFileViewer(
            file: File('/nonexistent/invented.wav'),
            doc: _doc(),
          ),
        ),
      );
      await settle(tester);
      expect(native.count('startPlayer'), 1, reason: 'playback auto-starts');
    }

    void pushCover() => navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('editor over the viewer')),
      ),
    );

    testWidgets('ending under another page leaves that page open', (
      tester,
    ) async {
      await openViewer(tester);
      pushCover();
      await settle(tester);

      await native.finishPlaying();
      await tester.pumpAndSettle();

      expect(find.text('editor over the viewer'), findsOneWidget);
    });

    testWidgets('pauses when another page covers it', (tester) async {
      await openViewer(tester);
      pushCover();
      await settle(tester);

      expect(native.count('pausePlayer'), 1);
    });

    testWidgets('stays open at the end and plays again on Play', (
      tester,
    ) async {
      await openViewer(tester);
      await native.finishPlaying();
      await settle(tester);

      expect(find.byType(SoundFileViewer), findsOneWidget);
      await tester.tap(find.byIcon(Icons.play_arrow));
      await settle(tester);
      expect(native.count('startPlayer'), 2);
      expect(find.byIcon(Icons.pause), findsOneWidget);
    });
  });
}
