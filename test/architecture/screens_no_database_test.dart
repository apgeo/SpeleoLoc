import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Screens and widgets never touch the database: they read repositories and
/// services from providers. They may import the database layer for its
/// types only — the row classes of `app_database.dart`, or what another
/// database file names in a `show` clause of types — and never name the
/// database itself, through its provider, its global or its class.
void main() {
  // Files that still reach the database, each waiting on its own change.
  // An entry that no longer offends fails the test, so the list only shrinks.
  const allowed = <String>{'lib/screens/settings/change_log_page.dart'};

  final databaseUse = RegExp(
    r'\b(appDatabaseProvider|appDatabase|AppDatabase)\b',
  );
  final databaseImport = RegExp(
    r'''^import\s+['"](?:package:speleoloc/|(?:\.\./)+)data/source/database/([\w/]+\.dart)['"]([^;]*);''',
    multiLine: true,
  );
  final showClause = RegExp(r'\bshow\s+([\w\s,]+)$');

  List<String> offencesIn(File file) {
    final text = file.readAsStringSync();
    final offences = <String>[];

    for (final m in databaseImport.allMatches(text)) {
      final target = m[1]!;
      if (target == 'app_database.dart') continue;
      final shown = showClause.firstMatch(m[2]!.trim())?[1];
      final typesOnly =
          shown != null &&
          shown
              .split(',')
              .map((s) => s.trim())
              .every((name) => RegExp(r'^[A-Z]\w*$').hasMatch(name));
      if (!typesOnly) offences.add('imports data/source/database/$target');
    }

    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final code = lines[i].split('//').first;
      if (code.trimLeft().startsWith('import ')) continue;
      final m = databaseUse.firstMatch(code);
      if (m != null) offences.add('${i + 1}: names ${m[1]}');
    }
    return offences;
  }

  final files = [
    for (final layer in ['lib/screens', 'lib/widgets'])
      ...Directory(layer)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')),
  ];

  test('screens and widgets reach the database only through providers', () {
    final offenders = <String>[];
    for (final file in files) {
      final path = p.posix.joinAll(p.split(p.normalize(file.path)));
      if (allowed.contains(path)) continue;
      for (final offence in offencesIn(file)) {
        offenders.add('$path: $offence');
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('every allowed file still reaches the database', () {
    final stale = [
      for (final path in allowed)
        if (offencesIn(File(path)).isEmpty) path,
    ];
    expect(stale, isEmpty, reason: 'remove them from the allowed list');
  });
}
