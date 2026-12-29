import 'dart:async';

import 'package:drift/drift.dart' show DatabaseConnectionUser;
import 'package:flutter/foundation.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/source/database/legacy_timestamps.dart';
import 'package:speleoloc/services/trip_log_method.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Well-known keys used in the `configurations` table.
///
/// Kept as string constants (not an enum) so callers can spell the key
/// exactly once and so new keys can be added without touching this file's
/// public API.
class ConfigKey {
  ConfigKey._();
  static const String deviceUuid = 'device_uuid';
  static const String currentUserUuid = 'current_user_uuid';

  /// JSON of the user that was selected before the whole database was
  /// replaced, kept until that user is matched or replaced in the new data.
  /// Device-local.
  static const String pendingUserHandover = 'pending_user_handover';
  static const String changeLogRetentionDays = 'change_log_retention_days';
  static const String tombstoneRetentionDays = 'tombstone_retention_days';
  // FTP sync (feat/sync-v2, Phase A).
  /// JSON array of [FtpProfile] — see `lib/services/sync/ftp/ftp_profile.dart`.
  static const String ftpProfiles = 'ftp_profiles';

  /// UUID of the profile selected as default for one-tap sync.
  static const String ftpDefaultProfileUuid = 'ftp_default_profile_uuid';

  /// Set when the caver deleted the profile the build seeds, so it is not
  /// put back on the next start. Device-local, and never in [synced]: it
  /// records this device's choice, so a database replace keeps this
  /// device's value rather than the replacing data's.
  static const String ftpSeededProfileDismissed =
      'ftp_seeded_profile_dismissed';

  /// JSON map `{ archiveFilename: iso8601Timestamp }` — filenames already
  /// imported from the remote (so future downloads skip them).
  static const String ftpSeenArchives = 'ftp_seen_archives';

  /// Server archives that are not downloaded again for now: ones that could
  /// not be read, until their size changes, and ones this app could not
  /// import, until it is updated or a few runs pass. Format in
  /// `FtpArchiveDeferrals`.
  static const String ftpUnreadableArchives = 'ftp_unreadable_archives';

  /// JSON map `{ profileUuid: timestampMs }` — the wall-clock time of the
  /// most recent successful upload to that profile. Used to decide whether
  /// a fresh upload is needed (local has unsynced changes when the latest
  /// `change_log.changed_at`, or the `updated_at` of a [synced] setting, is
  /// newer than this timestamp).
  static const String ftpLastUploadAt = 'ftp_last_upload_at';

  /// JSON map `{ profileUuid: count }` — how many of this device's changes were
  /// dated after its clock (made while it ran ahead) at the last upload to
  /// that profile, so a new one triggers an upload but the old ones do not
  /// trigger one on every run.
  static const String ftpUploadedFutureChanges = 'ftp_uploaded_future_changes';

  /// JSON map `{ profileUuid: timestampMs }` — the newest stamp of a synced
  /// setting in the last archive uploaded to that profile. A setting is due
  /// for upload when the newest stamp differs from it, not when it is newer
  /// than the upload: a stamp from a peer whose clock ran ahead would pass
  /// every upload until this clock caught up. Device-local.
  static const String ftpUploadedSyncedConfigAt =
      'ftp_uploaded_synced_config_at';

  /// Milliseconds of the last FTP sync that finished without an error,
  /// whether or not it moved anything: what a caver checks before going
  /// down is whether the data on the phone is current, and a run that found
  /// nothing to transfer answers that as well as one that did. A run that
  /// kept this device's changes back is no such sync, see
  /// [ftpLastReceivedAt]. Device-local.
  static const String ftpLastSyncedAt = 'ftp_last_synced_at';

  /// Milliseconds of the last FTP sync that took in what the others sent but
  /// left this device's own changes unsent. Device-local.
  static const String ftpLastReceivedAt = 'ftp_last_received_at';

  /// JSON map `{ server: bool }` — whether the caver lets protected caves be
  /// sent to that FTP server. See `FtpProtectedCavesConsent`. Device-local.
  static const String ftpProtectedCavesConsent = 'ftp_protected_caves_consent';

  /// JSON map `{ installation: bool }` — whether the caver lets caves that
  /// another SilexGIS installation protects be sent to that one. See
  /// `SilexgisProtectedCavesConsent`. Device-local.
  static const String silexgisProtectedCavesConsent =
      'silexgis_protected_caves_consent';

  /// JSON map `{ installation: bool }` — whether the protection marks of the
  /// caves from that SilexGIS installation are all here. See
  /// `ProtectionMarksCoverage`. Device-local.
  static const String protectionMarksRead = 'protection_marks_read';

  // SilexGIS server sync. Its own keys, deliberately not a new member of the
  // FTP protocol enum: an older build reading a profile whose protocol it does
  // not recognise falls back to plain FTP, and would try to speak FTP to an
  // HTTPS server with the caver's stored credential.
  /// JSON array of [SilexgisProfile] — see
  /// `lib/services/silexgis/silexgis_profile.dart`. Never a credential: the
  /// refresh token lives in the platform keystore.
  static const String silexgisProfiles = 'silexgis_profiles';

  /// UUID of the server profile a one-tap sync uses.
  static const String silexgisDefaultProfileUuid =
      'silexgis_default_profile_uuid';

  /// JSON map `{ profileUuid: { "setId": …, "settings": {…} } }` — the
  /// place-code part of the settings document each server's sync set carried
  /// on the last read. Device-local: it describes what a server said, and
  /// is only ever compared with this device's own settings.
  static const String silexgisServerPlaceCodeSettings =
      'silexgis_server_place_code_settings';

  /// Active trip log generation method id (see [TripLogMethod]).
  static const String tripLogMethod = 'trip_log_method';
  static const String tripLogRegenerateOnEdit = 'trip_log_regenerate_on_edit';

  /// The app's appearance on this device: a `ThemeMode` name (`system`,
  /// `light` or `dark`). Device-local, and never in [synced]: one caver's
  /// phone underground and another's tablet at camp want different ones.
  static const String themeMode = 'theme_mode';

  // ----- Place-code identifier (PCI) configuration -----
  /// Selected PCI assignment strategy id (e.g. `global_hierarchical`,
  /// `per_cave_sequential`, `per_area_sequential`). Synced.
  static const String placeCodeStrategy = 'place_code_strategy';

  /// JSON-encoded strategy-specific configuration (width, separator, alphabet
  /// hint, etc.). Synced.
  static const String placeCodeStrategyConfig = 'place_code_strategy_config';

  /// QCRI mode (`plain` or `hash`). Synced.
  static const String qcriMode = 'qcri_mode';

  /// JSON-encoded QCRI hash configuration (length, retry settings). Synced.
  static const String qcriHashConfig = 'qcri_hash_config';

  /// The only keys that travel between devices in sync and merge archives.
  /// Everything else is device-only: sync endpoints and profiles, the device
  /// and user identity, and sync bookkeeping. The receiving device decides
  /// from this set alone, never from the `is_synced` flag on an incoming
  /// row, so an archive cannot repoint a profile whose stored password or
  /// token is keyed by its uuid.
  static const Set<String> synced = {
    placeCodeStrategy,
    placeCodeStrategyConfig,
    qcriMode,
    qcriHashConfig,
  };

  // ----- Archive / sync import-export behaviour -----
  /// JSON object controlling archive import/export behaviour.
  /// Schema: `{ "copy_device_uuid_from_archive_on_import": bool }`.
  /// Default (absent key or absent field): all flags are `false`.
  ///
  /// `copy_device_uuid_from_archive_on_import` — when `true`, the
  /// device_uuid found inside the imported archive is written into
  /// `configurations` after a replace-import, overriding the local
  /// device identity.  When `false` (default) the local device_uuid
  /// is preserved across replace-imports.
  static const String archiveSyncImportExportConfig =
      'archive_sync_import_export_config';

  /// Set once this database file has had its legacy timestamps in seconds
  /// converted. Device-local, and never in [synced]: a copy carrying it
  /// would make the receiving database skip its own conversion. Defined
  /// beside the conversion, which the database runs on open.
  static const String legacyTimestampsNormalized =
      legacyTimestampsNormalizedKey;
}

/// Provides the identity used to populate `created_by_user_uuid` and
/// `last_modified_by_user_uuid` on every repository write, plus the
/// device's persistent UUID used on archive exports.
///
/// The current user is stored as a well-known row in the `configurations`
/// table (key = [ConfigKey.currentUserUuid]). Changing it emits a new
/// value on [currentUserUuid] so listeners (mostly the UI drawer) can
/// refresh.
///
/// The device UUID is seeded by the v9 migration. If the row is missing
/// (fresh install that started at v9) one is generated on first read.
class CurrentUserService {
  CurrentUserService(this._db, this._users, this._configs);

  /// Username of the user created automatically when something is written
  /// before anyone has been chosen. It stands for nobody in particular, so
  /// it is never offered as a choice and never kept as an identity.
  static const String systemUsername = 'system';

  final AppDatabase _db;
  final IUserRepository _users;
  final IConfigurationRepository _configs;
  final _log = AppLogger.of('CurrentUserService');

  /// The committed selection. A change made inside a transaction reaches it
  /// only after that transaction commits, so a rollback never leaves it
  /// naming a user or a selection that no longer exists. Code that stamps
  /// writes reads [selectedUserUuid], which also sees its own transaction's
  /// change.
  final ValueNotifier<Uuid?> currentUserUuid = ValueNotifier<Uuid?>(null);
  final ValueNotifier<Uuid?> deviceUuid = ValueNotifier<Uuid?>(null);

  Future<void>? _initFuture;

  /// The latest selection made inside a transaction and not yet confirmed
  /// by a committed read. Drift runs one transaction at a time on this
  /// database, so a caller inside any transaction — the one that made the
  /// change or a savepoint nested in it, which has an engine of its own — is
  /// inside the transaction this selection belongs to.
  _Selection? _uncommitted;

  /// Counts selection changes, so a committed read that a later change
  /// overtook does not overwrite it.
  int _selectionChanges = 0;

  // Drift has no commit hook and no public way to tell a caller inside a
  // transaction from one outside it: inside one, the engine resolved for the
  // zone is the transaction's own.
  // ignore: invalid_use_of_internal_member
  DatabaseConnectionUser get _engine => _db.resolvedEngine;

  /// The selected user as the caller sees it: inside a transaction that
  /// changed the selection, that change; otherwise [currentUserUuid].
  Uuid? get selectedUserUuid {
    final uncommitted = _uncommitted;
    if (uncommitted == null || identical(_engine, _db)) {
      return currentUserUuid.value;
    }
    return uncommitted.uuid;
  }

  /// Loads `device_uuid` and `current_user_uuid` from `configurations` and
  /// publishes them on the notifiers. Idempotent, and safe to call
  /// concurrently: every caller awaits the *same* load, so awaiting the
  /// return value always observes the finished state.
  ///
  /// The previous implementation set an `_initialized` flag synchronously
  /// before its first `await`, so a second concurrent call (e.g. `main()`
  /// awaiting after the provider kicked off a fire-and-forget init) returned
  /// immediately while the values were still null — the writes that follow
  /// would then be attributed to a null user/device.
  ///
  /// A failed load is not cached, so a retry after a failed start loads
  /// again instead of getting the same error back.
  Future<void> initialize() => _initFuture ??= _doInitialize().then(
    (_) {},
    onError: (Object e, StackTrace st) {
      _initFuture = null;
      Error.throwWithStackTrace(e, st);
    },
  );

  Future<void> _doInitialize() async {
    deviceUuid.value = await _readOrCreateDeviceUuid();
    currentUserUuid.value = await _readCurrentUserUuid();
    _log.info(
      'Initialized: device=${deviceUuid.value}, user=${currentUserUuid.value}',
    );
  }

  Future<Uuid?> _readCurrentUserUuid() async {
    final text = await _readConfig(ConfigKey.currentUserUuid);
    return Uuid.tryParse(text);
  }

  Future<Uuid> _readOrCreateDeviceUuid() async {
    final text = await _readConfig(ConfigKey.deviceUuid);
    final existing = Uuid.tryParse(text);
    if (existing != null) return existing;
    final fresh = Uuid.v7();
    await _writeConfig(ConfigKey.deviceUuid, fresh.toString());
    return fresh;
  }

  /// Returns the user UUID to stamp on writes. Throws if no current user is
  /// configured and no default can be created. Most call sites should use
  /// [currentOrSystem] instead.
  Future<Uuid> requireCurrent() async {
    final id = selectedUserUuid;
    if (id == null) {
      throw StateError(
        'No current user is configured. Select one in Settings > Users.',
      );
    }
    return id;
  }

  /// Whether [username] may not be given to a person: it would pass for the
  /// automatic user. Compared without case or surrounding blanks, so
  /// "System" cannot sit beside it looking the same in every list.
  static bool isReservedUsername(String username) =>
      username.trim().toLowerCase() == systemUsername;

  /// Returns the currently selected user's UUID, or creates and selects a
  /// built-in "system" user if none exists. Used on first-run writes before
  /// the user has opened the Users settings page.
  ///
  /// Several writes start together on a first run, so creation is
  /// idempotent rather than shared: each caller runs its own statements in
  /// its own zone. Waiting on a lookup started by another caller would hang
  /// a caller inside a transaction whenever that lookup was queued outside
  /// it, and would hand out a row that a rolled-back transaction removed.
  Future<Uuid> currentOrSystem() async {
    final cur = selectedUserUuid;
    if (cur != null) return cur;
    final id = await _users.findOrAddSelfAuthored(
      username: systemUsername,
      firstName: 'System',
      details: 'Auto-generated default user.',
    );
    await setCurrentUser(id);
    return id;
  }

  Future<void> setCurrentUser(Uuid uuid) async {
    await _writeConfig(ConfigKey.currentUserUuid, uuid.toString());
    _publishSelection(uuid);
    _log.info('Current user changed to $uuid');
  }

  Future<void> clearCurrentUser() async {
    await _deleteConfig(ConfigKey.currentUserUuid);
    _publishSelection(null);
  }

  void _publishSelection(Uuid? uuid) {
    final change = ++_selectionChanges;
    final engine = _engine;
    if (identical(engine, _db)) {
      _uncommitted = null;
      currentUserUuid.value = uuid;
      return;
    }
    _uncommitted = _Selection(uuid);
    // Read outside the transaction: the read queues behind it and sees what
    // its commit or rollback kept. Not awaited, since awaiting from inside
    // would wait on the transaction's own end.
    unawaited(Zone.root.run(() => _publishCommittedSelection(change)));
  }

  Future<void> _publishCommittedSelection(int change) async {
    try {
      final committed = await _readCurrentUserUuid();
      if (change == _selectionChanges) {
        _uncommitted = null;
        currentUserUuid.value = committed;
      }
    } catch (e, st) {
      _log.warning('Could not read the committed user selection', e, st);
    }
  }

  /// Reads the active trip log generation method from `configurations`.
  /// Falls back to [TripLogMethod.classic] when unset or unrecognized.
  Future<TripLogMethod> getTripLogMethod() async {
    final id = await _readConfig(ConfigKey.tripLogMethod);
    return TripLogMethod.fromId(id);
  }

  /// Persists the active trip log generation method.
  Future<void> setTripLogMethod(TripLogMethod method) async {
    await _writeConfig(ConfigKey.tripLogMethod, method.id);
  }

  /// Whether editing a trip's points regenerates its log. Off unless the
  /// user turns it on: regenerating replaces text typed into the log, and
  /// losing that silently is worse than a log that says it is out of date.
  Future<bool> getTripLogRegenerateOnEdit() async =>
      await _readConfig(ConfigKey.tripLogRegenerateOnEdit) == 'true';

  Future<void> setTripLogRegenerateOnEdit(bool value) =>
      _writeConfig(ConfigKey.tripLogRegenerateOnEdit, value.toString());

  Future<String?> _readConfig(String title) => _configs.readString(title);

  Future<void> _writeConfig(String title, String value) =>
      _configs.writeString(title, value);

  Future<void> _deleteConfig(String title) => _configs.delete(title);
}

class _Selection {
  const _Selection(this.uuid);
  final Uuid? uuid;
}
