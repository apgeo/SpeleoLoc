import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:speleoloc/services/test_archive_import_service.dart';

void main() {
  test('fetchArchiveBytes reads an existing local file directly', () async {
    // Mirrors the "local archive" run workflow: test_archive_url points at a
    // real file on disk (absolute path). It must be read from the filesystem,
    // not looked up as a bundled asset.
    final tmp = File(
      '${Directory.systemTemp.path}/spl_archive_'
      '${DateTime.now().microsecondsSinceEpoch}.zip',
    );
    final bytes = Uint8List.fromList([0x50, 0x4b, 0x03, 0x04, 1, 2, 3]);
    await tmp.writeAsBytes(bytes, flush: true);
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete();
    });

    final out = await TestArchiveImportService.fetchArchiveBytes(tmp.path);
    expect(out, equals(bytes));
  });

  test('fetchArchiveBytes throws when the value is empty/blank', () async {
    await expectLater(
      TestArchiveImportService.fetchArchiveBytes('   '),
      throwsA(isA<Exception>()),
    );
  });

  test('a failed download names neither in the log nor in the error the '
      'address it came from', () async {
    // The address can carry an access token; logs and error texts are
    // shown and shared.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..statusCode = HttpStatus.notFound
        ..close();
    });
    const secret = 'invented-token-7f3a';
    final url = 'http://127.0.0.1:${server.port}/$secret/archive.zip';
    final logged = <String>[];
    final records = Logger.root.onRecord.listen((r) => logged.add(r.message));
    addTearDown(records.cancel);

    Object? error;
    try {
      await TestArchiveImportService.fetchArchiveBytes(url);
    } on Exception catch (e) {
      error = e;
    }

    expect(error, isNotNull);
    expect('$error', contains('404'));
    expect('$error', isNot(contains(secret)));
    expect(logged, isNot(contains(contains(secret))));
  });

  test('isRemoteUrl distinguishes URLs from local paths', () {
    expect(
      TestArchiveImportService.isRemoteUrl('https://example.com/a.zip'),
      isTrue,
    );
    expect(
      TestArchiveImportService.isRemoteUrl('http://example.com/a.zip'),
      isTrue,
    );
    expect(
      TestArchiveImportService.isRemoteUrl(r'C:\temp\test_data\a.zip'),
      isFalse,
    );
    expect(
      TestArchiveImportService.isRemoteUrl('assets/test_archive/a.zip'),
      isFalse,
    );
  });
}
