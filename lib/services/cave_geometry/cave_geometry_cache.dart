import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_files.dart';
import 'package:speleoloc/services/cave_geometry/survey_centreline_codec.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_reader.dart';
import 'package:speleoloc/services/cave_geometry/walls_glb_writer.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/utils/file_digest.dart';
import 'package:speleoloc/utils/part_file_write.dart';
import 'package:speleoloc/utils/serial_queue.dart';

/// A survey file's cave, ready to be placed and drawn.
class CaveGeometry {
  const CaveGeometry({
    required this.sha256Hex,
    required this.centreline,
    required this.wallTriangles,
    required this.wallsGlb,
  });

  /// Of the survey file, in lower case.
  final String sha256Hex;
  final SurveyCentreline centreline;

  /// How many triangles the walls in the survey file have.
  final int wallTriangles;

  /// The walls about [SurveyCentreline.origin], unturned and unscaled, or
  /// null when there are none to draw.
  final File? wallsGlb;

  /// Whether the file has walls that are left out for being too many.
  bool get wallsTooLarge => wallTriangles > 0 && wallsGlb == null;
}

typedef _Limits = ({int wallTriangles, int legs, int bytes});

/// Keeps what survey files draw, so that a cave opens without its file being
/// read again.
///
/// Entries are named by the survey file's content, and hold nothing about
/// where the cave is beyond what that file says.
class CaveGeometryCache {
  CaveGeometryCache({
    required Future<Directory> Function() directory,
    this.maxWallTriangles = 1000000,
    this.maxLegs = 1000000,
  }) : _directory = directory;

  final Future<Directory> Function() _directory;

  /// Above this many triangles the walls are left out: a phone would run out
  /// of graphics memory over them.
  final int maxWallTriangles;

  /// Above this many legs, wall shots included, a file is refused.
  ///
  /// Opening a cave may take about 400 MB of memory beyond what the app has
  /// already. A million legs, none of them wall shots, measured 320 by the
  /// time the line is written out for the page. Very long caves have several
  /// hundred thousand, wall shots included.
  final int maxLegs;

  /// Above this size a file is refused without being read.
  ///
  /// For the same 400 MB, measured with files of this size filled in
  /// different ways: a `.3d` took 300 when full of legs and 380 with the
  /// longest names the reader accepts, a `.lox` 310 when full of legs and
  /// 335 when full of walls. Either holds 700,000 legs and more with their
  /// stations; a `.lox` writes the same leg several times as long.
  static int _maxFileBytes(SurveyModelFormat format) => switch (format) {
    SurveyModelFormat.survex3d => 32 * 1024 * 1024,
    SurveyModelFormat.lox => 128 * 1024 * 1024,
  };

  /// Two reads of one file would write the same files at once.
  final SerialQueue _queue = SerialQueue();

  /// The cave in [surveyFile], read on another isolate unless it is here.
  ///
  /// Throws a [SurveyGeometryException] when the file gives no whole cave,
  /// and a [FileSystemException] when it cannot be read or the entry cannot
  /// be written.
  Future<CaveGeometry> open(File surveyFile, SurveyModelFormat format) async {
    final folder = (await _directory()).path;
    final path = surveyFile.path;
    final limits = (
      wallTriangles: maxWallTriangles,
      legs: maxLegs,
      bytes: _maxFileBytes(format),
    );
    late final CaveGeometry geometry;
    await _queue.add(() async {
      geometry = await _openElsewhere(path, format, folder, limits);
    });
    return geometry;
  }

  // Static, so that the closure sent to the isolate holds only these values.
  static Future<CaveGeometry> _openElsewhere(
    String path,
    SurveyModelFormat format,
    String folder,
    _Limits limits,
  ) => Isolate.run(() {
    final size = File(path).lengthSync();
    if (size > limits.bytes) {
      throw SurveyGeometryException.tooLarge('$size bytes');
    }
    final known = _held(CaveGeometryFiles(folder, _digest(path)), limits);
    return known ?? _make(path, format, folder, limits);
  });

  static String _digest(String path) => FileDigest.ofSync(path).sha256Hex;

  /// The entry in [files], or null when it is missing, of another version or
  /// not whole.
  static CaveGeometry? _held(CaveGeometryFiles files, _Limits limits) {
    try {
      if (!files.line.existsSync()) return null;
      final (:line, :wallTriangles) = const SurveyCentrelineCodec().decode(
        files.line.readAsBytesSync(),
      );
      final drawn = wallTriangles > 0 && wallTriangles <= limits.wallTriangles;
      if (drawn && !files.walls.existsSync()) return null;
      return CaveGeometry(
        sha256Hex: files.sha256Hex,
        centreline: line,
        wallTriangles: wallTriangles,
        wallsGlb: drawn ? files.walls : null,
      );
    } on SurveyGeometryException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  static CaveGeometry _make(
    String path,
    SurveyModelFormat format,
    String folder,
    _Limits limits,
  ) {
    final bytes = File(path).readAsBytesSync();
    final geometry = readSurveyGeometry(bytes, format);
    // Of these very bytes: a sync may have put another file in place since
    // the first look.
    final files = CaveGeometryFiles(folder, sha256.convert(bytes).toString());
    final line = geometry.centreline;
    if (line.legs.length > limits.legs) {
      throw SurveyGeometryException.tooLarge('${line.legs.length} legs');
    }
    final triangles = geometry.walls.triangleCount;
    final drawn = triangles > 0 && triangles <= limits.wallTriangles;

    Directory(folder).createSync(recursive: true);
    if (drawn) {
      final glb = writeWallsGlb(geometry.walls, line.origin);
      writeThroughPartSync(files.walls, (out) => out.writeFromSync(glb));
    }
    // Last, since an entry counts as whole once this file is there.
    final encoded = const SurveyCentrelineCodec().encode(
      line,
      wallTriangles: triangles,
    );
    writeThroughPartSync(files.line, (out) => out.writeFromSync(encoded));
    return CaveGeometry(
      sha256Hex: files.sha256Hex,
      centreline: line,
      wallTriangles: triangles,
      wallsGlb: drawn ? files.walls : null,
    );
  }
}
