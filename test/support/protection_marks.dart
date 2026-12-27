import 'package:speleoloc/data/source/database/app_database.dart';

/// An invented installation, by the key its marks are kept under.
const inventedInstallation = 'invented-installation';

/// Marks [uuid] on this phone as an installation's download would: its exact
/// location is guarded, or no longer is.
Future<void> markProtection(
  AppDatabase db,
  Uuid uuid, {
  bool on = true,
  DateTime? at,
  String serverKey = inventedInstallation,
}) => db
    .into(db.locationProtection)
    .insertOnConflictUpdate(
      LocationProtectionCompanion.insert(
        entityUuid: uuid,
        serverKey: serverKey,
        isProtected: on,
        serverUpdatedAt: (at ?? DateTime.utc(2026, 10)).microsecondsSinceEpoch,
      ),
    );
