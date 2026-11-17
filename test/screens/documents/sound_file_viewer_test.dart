import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/viewers/sound_file_viewer.dart';
import 'package:speleoloc/utils/localization.dart';

/// A recording that cannot be prepared says so instead of spinning for ever.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  testWidgets('a recording that cannot be opened shows a message', (
    tester,
  ) async {
    // The player's native side refuses the file, as it does for a damaged
    // recording.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('simform_audio_waveforms_plugin/methods');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'preparePlayer') {
        throw PlatformException(code: 'prepare', message: 'cannot open');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SoundFileViewer(
            file: File('/nonexistent/invented.wav'),
            doc: DocumentationFile(
              uuid: Uuid.v7(),
              title: 'Invented recording',
              fileName: 'documentation_files/invented.wav',
              fileSize: 1,
              fileType: 'sound',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text(LocServ.inst.t('sound_playback_failed')), findsOneWidget);
  });
}
