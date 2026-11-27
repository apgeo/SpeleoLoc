import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/utils/part_file_write.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('speleoloc_part_write_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  List<String> names() =>
      dir.listSync().map((e) => p.basename(e.path)).toList()..sort();

  group('writeThroughPart', () {
    test(
      'a write that fails halfway leaves no file at the final name',
      () async {
        final dest = File(p.join(dir.path, 'photo.jpg'));
        await expectLater(
          writeThroughPart(dest, (out) async {
            await out.writeFrom(List<int>.filled(1000, 7));
            throw const FileSystemException('invented disk full');
          }),
          throwsA(isA<FileSystemException>()),
        );
        expect(names(), isEmpty);
      },
    );

    test(
      'a write that fails halfway keeps what the file held before',
      () async {
        final dest = File(p.join(dir.path, 'photo.jpg'));
        await dest.writeAsString('earlier whole content');
        await expectLater(
          writeThroughPart(dest, (out) async {
            await out.writeFrom([1, 2, 3]);
            throw StateError('invented failure');
          }),
          throwsStateError,
        );
        expect(await dest.readAsString(), 'earlier whole content');
        expect(names(), ['photo.jpg']);
      },
    );

    test('a whole write replaces the file and leaves no part', () async {
      final dest = File(p.join(dir.path, 'photo.jpg'));
      await dest.writeAsString('old');
      // A part left by a killed run is simply overwritten.
      await partFileOf(dest).writeAsString('stale part from a killed run');
      await writeThroughPart(dest, (out) => out.writeFrom([9, 8, 7]));
      expect(await dest.readAsBytes(), [9, 8, 7]);
      expect(names(), ['photo.jpg']);
    });
  });

  group('writeThroughPartSync', () {
    test('a write that fails halfway keeps what the file held before', () {
      final dest = File(p.join(dir.path, 'model.3d'));
      dest.writeAsStringSync('earlier');
      expect(
        () => writeThroughPartSync(dest, (out) {
          out.writeFromSync([1, 2, 3]);
          throw const FileSystemException('invented');
        }),
        throwsA(isA<FileSystemException>()),
      );
      expect(dest.readAsStringSync(), 'earlier');
      expect(names(), ['model.3d']);
    });
  });

  group('copyThroughPart', () {
    test('copies the bytes of a file larger than one read chunk', () async {
      final source = File(p.join(dir.path, 'source.bin'));
      final bytes = List<int>.generate(300000, (i) => i * 31 & 0xff);
      await source.writeAsBytes(bytes);
      final dest = File(p.join(dir.path, 'dest.bin'));
      await copyThroughPart(source, dest);
      expect(await dest.readAsBytes(), bytes);
      expect(names(), ['dest.bin', 'source.bin']);
    });

    test(
      'a source that cannot be read leaves no file at the final name',
      () async {
        final dest = File(p.join(dir.path, 'dest.bin'));
        await expectLater(
          copyThroughPart(File(p.join(dir.path, 'missing.bin')), dest),
          throwsA(isA<FileSystemException>()),
        );
        expect(names(), isEmpty);
      },
    );
  });
}
