import 'dart:convert';

import 'package:speleoloc/data/source/database/app_database.dart';

/// One change-log entry: its type (a `ChangeType` value) and the old values
/// it kept, decoded to text. A value too long for the log reads as null.
typedef LoggedChange = ({
  Uuid entity,
  int type,
  Map<String, String?> oldValues,
});

/// Every change-log entry of [table], in the order written.
Future<List<LoggedChange>> loggedChanges(AppDatabase db, String table) async {
  final headers = await (db.select(
    db.changeLog,
  )..where((c) => c.entityTable.equals(table))).get();
  final fields = await db.select(db.changeLogField).get();
  return [
    for (final h in headers)
      (
        entity: h.entityUuid,
        type: h.changeType,
        oldValues: {
          for (final f in fields.where((f) => f.changeUuid == h.uuid))
            f.fieldName: f.oldValueShort == null
                ? null
                : utf8.decode(f.oldValueShort!),
        },
      ),
  ];
}
