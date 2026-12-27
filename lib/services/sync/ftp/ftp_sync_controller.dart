import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/sync/ftp/ftp_archive_deferrals.dart';
import 'package:speleoloc/services/sync/ftp/ftp_host_key_store.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_numbers.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_protected_caves_consent.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_progress.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transfer_progress_throttle.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport_factory.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport_guard.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';

/// Archive filename prefix (see [SyncArchiveService.exportToZip]).
const String _archivePrefix = 'speleo_loc_sync_';
const String _archiveSuffix = '.zip';

/// Sidecar filename suffix for the SHA-256 hex digest of an archive.
///
/// Each `<name>.zip` is published alongside `<name>.zip.sha256` containing
/// the lowercase hex digest of the archive. Consumers download both and
/// verify the local file's hash before importing — this catches both
/// transport-layer corruption (FTP libraries dropping bytes on certain
/// platforms) and corruption-at-rest on the FTP server.
const String _sha256Suffix = '.sha256';

/// An archive is uploaded under `<name>.zip.part` and renamed once complete,
/// so peers never list a half-written archive under a name they would import.
const String _partSuffix = '.part';

/// Strict archive filename: `speleo_loc_sync_<timestampMs>_<deviceUuidHex>.zip`.
/// The device-uuid suffix is mandatory — every archive is the snapshot of a
/// specific source device, and per-device dedup on listing requires that
/// origin to be present in the filename. It is the full 32-digit uuid; older
/// apps wrote only its first 8 digits, which [_DeviceKeys] still reads.
final RegExp _archiveNameRe = RegExp(
  r'^speleo_loc_sync_(\d+)_([a-fA-F0-9]+)\.zip$',
);

/// Orchestrates one FTP sync pass and broadcasts live progress to the UI.
///
/// ### Flow (per design answers)
///   1. Connect to the configured default profile
///   2. List the remote folder, filter out archives already seen locally
///      and ones that were unreadable and have not changed since
///   3. For each unseen archive, oldest-first: download then import (silent
///      last-writer-wins — no UI prompts during FTP sync)
///   4. Generate a fresh local archive reflecting the merged state
///   5. Upload the fresh archive under a `.part` name, then rename it
///   6. Persist the seen-archive list (including our own upload so the next
///      run skips it) and disconnect
///
/// ### Pause semantics
/// Per the user's design decision, "pause" means *cancel the current step
/// while retaining progress state*; "resume" restarts the current step from
/// scratch. In Phase B we surface [cancel] only; [pause]/[resume] land in
/// the detail screen (Phase C) on top of the same [CancelToken] plumbing.
///
/// ### Threading
/// Runs on the main isolate. All heavy work is I/O-bound (network, zipped
/// file IO with stream sinks), so the UI thread stays responsive without
/// needing a separate isolate. Moving archive generation off-thread is a
/// future refinement — it is tracked in the dev log.
class FtpSyncController extends ChangeNotifier {
  final AppDatabase _db;
  final FtpProfileRepository _profileRepo;
  final SyncArchiveService _archiveService;
  final CurrentUserService _currentUser;
  final FtpHostKeyStore _hostKeys;
  final FtpTransportBuilder? _transportBuilderOverride;
  final Future<String> Function() _appVersionReader;
  final Duration _silenceLimit;

  // Syncs run without a dialog, so a server's first host key is trusted
  // without asking and reported in the log instead.
  late final FtpTransportBuilder _transportBuilder =
      _transportBuilderOverride ?? ftpTransportBuilder(hostKeys: _hostKeys);

  final _log = AppLogger.of('FtpSyncController');

  FtpSyncProgress _progress = FtpSyncProgress.idle();
  CancelToken? _cancelToken;
  Completer<void>? _runCompleter;

  /// The start in progress, from the call until the run is over.
  Future<void>? _starting;

  /// Set while a pause is pending so the outer cancel handler routes to the
  /// `paused` terminal phase instead of `cancelled`.
  bool _pauseRequested = false;

  /// Completed with the user's answer while a run waits in
  /// [FtpSyncPhase.awaitingConfirmation].
  Completer<bool>? _deletionAnswer;

  /// Completed with the user's answer to sending protected caves, or with
  /// null when the question goes unanswered, while a run waits on it in
  /// [FtpSyncPhase.awaitingConfirmation].
  Completer<FtpProtectedCavesAnswer?>? _protectedCavesAnswer;

  late final _protectedCaves = ProtectedCavesService(_db);
  late final _protectedCavesConsent = FtpProtectedCavesConsent(_db);

  // Speed / ETA rolling window for the current file transfer step. Cleared
  // each time we enter a fresh download/upload step.
  final List<_SpeedSample> _speedSamples = <_SpeedSample>[];
  static const int _maxSpeedSamples = 8;

  // Rolling log buffer cap.
  static const int _maxLogEntries = 200;

  static const int _maxWarningsPerArchive = 20;

  /// How far a date may run ahead of this device's clock before it is taken
  /// for a wrong clock rather than ordinary drift between phones.
  static const Duration _clockTolerance = Duration(hours: 1);

  FtpSyncController({
    required AppDatabase db,
    required FtpProfileRepository profileRepository,
    required SyncArchiveService archiveService,
    required CurrentUserService currentUserService,
    FtpHostKeyStore? hostKeyStore,
    FtpTransportBuilder? transportBuilder,
    Future<String> Function()? appVersionReader,
    Duration transferSilenceLimit = FtpTransportGuard.defaultSilenceLimit,
  }) : _db = db,
       _profileRepo = profileRepository,
       _archiveService = archiveService,
       _currentUser = currentUserService,
       _hostKeys = hostKeyStore ?? FtpHostKeyStore(),
       _transportBuilderOverride = transportBuilder,
       _appVersionReader = appVersionReader ?? _defaultAppVersion,
       _silenceLimit = transferSilenceLimit;

  /// Latest live progress snapshot. Listeners are notified via
  /// [ChangeNotifier.notifyListeners] on every change.
  FtpSyncProgress get progress => _progress;

  /// Whether a run is under way. [progress] shows how a run ended before it
  /// has closed its connection and saved what it learnt, and the run counts
  /// as running until it has: the database must not be replaced under those
  /// writes.
  bool get isRunning => _progress.isRunning || _runCompleter != null;

  /// Fires one end-to-end sync using the default profile. Resolves when the
  /// pass completes, fails or is cancelled.
  ///
  /// Safe to call when already running: the call is ignored and the existing
  /// run's completion future is returned. A call made once [progress] shows
  /// how the last run ended, while that run still closes, starts a new run
  /// as soon as it is over.
  Future<void> startDefault() {
    if (_progress.isRunning) {
      _log.info('startDefault(): already running — ignoring');
      return _runCompleter?.future ?? Future<void>.value();
    }
    final starting = _starting;
    if (starting != null) {
      // To the caller the last run looks over — a tap on Sync right after it
      // ended — so this asks for a new run rather than joining that one.
      if (_runCompleter != null) {
        _log.info('startDefault(): last run still closing — starting after');
        return starting.then((_) => startDefault());
      }
      // The run only counts as running once the profile and password are
      // read, so a second call in that window must join the first.
      _log.info('startDefault(): already starting — ignoring');
      return starting;
    }
    final started = _startDefault().whenComplete(() => _starting = null);
    _starting = started;
    return started;
  }

  Future<void> _startDefault() async {
    final profile = await _profileRepo.getDefaultProfile();
    if (profile == null) {
      _fail('no_default_profile');
      return;
    }
    // Checked before the password is read and before any transport exists:
    // FTPS cannot authenticate the server, and an injected transport must not
    // get the chance to dial either.
    if (profile.protocol == FtpProtocol.ftps) {
      _failFtpsUnsupported(profile.displayName);
      return;
    }
    final password = await _profileRepo.readPassword(profile.profileUuid);
    if (password == null || password.isEmpty) {
      _fail('no_password_stored');
      return;
    }
    return _run(profile, password);
  }

  /// Requests cancellation of the in-flight run. The connection is dropped
  /// and the step in flight given up at once, even one stalled on a dead
  /// link; the run resolves on the [FtpSyncPhase.cancelled] terminal state.
  /// A paused run, which holds no connection, simply becomes cancelled.
  void cancel() {
    if (_progress.isPaused) {
      _appendLog(FtpSyncLogLevel.warning, 'Sync cancelled');
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.cancelled,
          statusMessage: 'ftp_phase_cancelled',
        ),
      );
      return;
    }
    final token = _cancelToken;
    if (token == null) return;
    _pauseRequested = false;
    _appendLog(FtpSyncLogLevel.warning, 'Cancellation requested');
    token.cancel();
    _answerDeletions(apply: false);
    _answerProtectedCaves(null);
  }

  /// Pauses the in-flight run: the current step is cancelled and the run
  /// enters the [FtpSyncPhase.paused] terminal state. [resume] restarts the
  /// whole pipeline from scratch; because imports are idempotent (LWW),
  /// re-processing already-imported archives is safe, only wastes bandwidth.
  void pause() {
    final token = _cancelToken;
    if (token == null || !_progress.isRunning) return;
    _pauseRequested = true;
    _appendLog(FtpSyncLogLevel.info, 'Pause requested');
    token.cancel();
    _answerDeletions(apply: false);
    _answerProtectedCaves(null);
  }

  /// Answers [FtpSyncProgress.pendingDeletions]: imports the archive with
  /// its deletions, and the run goes on.
  void applyPendingDeletions() {
    if (_deletionAnswer == null) return;
    _appendLog(FtpSyncLogLevel.info, 'Deletions accepted');
    _answerDeletions(apply: true);
  }

  /// Answers [FtpSyncProgress.pendingDeletions]: leaves the archive aside,
  /// keeping this device's records, and the run goes on. The archive is
  /// offered again on the next run.
  void skipPendingDeletions() {
    if (_deletionAnswer == null) return;
    _answerDeletions(apply: false);
  }

  /// Answers [FtpSyncProgress.pendingProtectedCaves]: with `send` the run
  /// uploads this device's data, without it the run only receives. Later
  /// runs with this server go by the same answer, unless it was given while
  /// marks were missing.
  void answerProtectedCaves(FtpProtectedCavesAnswer answer) =>
      _answerProtectedCaves(answer);

  /// Takes the question a run waits on as "not now" when nobody answered
  /// it — the page asking was left. Nothing is deleted: the archive is left
  /// aside, as [skipPendingDeletions] does. Nothing is sent either, and as
  /// nothing was answered the next sync asks again. The run finishes rather
  /// than holding off restores and later syncs while it waits for someone
  /// who has moved on.
  void leaveQuestionUnanswered() {
    if (_deletionAnswer case final answer? when !answer.isCompleted) {
      _appendLog(
        FtpSyncLogLevel.warning,
        'The question about deletions was not answered: taken as not now.',
      );
      _answerDeletions(apply: false);
    }
    _answerProtectedCaves(null);
  }

  bool _attended = true;

  /// Whether the app is in front of someone. While it is not — sent to the
  /// background, the screen off — no question is asked, and one already
  /// asked is taken as "not now"
  /// ([leaveQuestionUnanswered]).
  void setAttended(bool attended) {
    _attended = attended;
    if (!attended) leaveQuestionUnanswered();
  }

  void _answerDeletions({required bool apply}) {
    final answer = _deletionAnswer;
    if (answer != null && !answer.isCompleted) answer.complete(apply);
  }

  void _answerProtectedCaves(FtpProtectedCavesAnswer? given) {
    final answer = _protectedCavesAnswer;
    if (answer != null && !answer.isCompleted) answer.complete(given);
  }

  /// Why this device's data must not go to [profile]'s server, or null when it
  /// may. It always may while no protected cave is in it and the marks are
  /// all here; otherwise the user's answer for that server decides, asked for
  /// when there is none. [onAsked] is called when the run waited for it.
  /// Throws [TransferCancelledException] when the run is cancelled or paused
  /// meanwhile.
  ///
  /// While marks are missing the answer is for this run only: a yes would
  /// otherwise cover caves nobody has named yet, and a no would outlast the
  /// sync that names them. A yes given before does not cover them either, and
  /// "Only receive" decides only when a protected cave is known.
  Future<FtpUnsentReason?> _reasonNotToSend(
    FtpProfile profile,
    CancelToken token, {
    required void Function() onAsked,
  }) async {
    final caves = await _protectedCaves.protectedCavesIn(
      const LeavingEverything(),
    );
    final marksMissing = !await _protectedCaves.coverage.isComplete();
    if (caves.isEmpty && !marksMissing) return null;
    final known = await _protectedCavesConsent.answerFor(profile);
    if (known != null && (!marksMissing || (!known && caves.isNotEmpty))) {
      _appendLog(
        known ? FtpSyncLogLevel.info : FtpSyncLogLevel.warning,
        '${caves.length} protected cave(s) on this device: '
        '${known ? 'sent, as you chose' : 'nothing is sent, as you chose'} '
        'for this server',
      );
      return known ? null : FtpUnsentReason.protectedCaves;
    }
    if (_attended) {
      final answer = Completer<FtpProtectedCavesAnswer?>();
      _protectedCavesAnswer = answer;
      _appendLog(
        FtpSyncLogLevel.warning,
        'This device holds ${caves.length} protected cave(s)'
        '${marksMissing ? ', and maybe more not known yet' : ''}. '
        'Waiting for your answer before anything is sent.',
      );
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.awaitingConfirmation,
          statusMessage: 'ftp_phase_awaitingConfirmation',
          clearCurrentFileName: true,
          pendingProtectedCaves: FtpPendingProtectedCaves(
            serverName: profile.displayName,
            titles: [for (final cave in caves) cave.title],
            marksMissing: marksMissing,
          ),
        ),
      );
      final FtpProtectedCavesAnswer? given;
      try {
        given = await answer.future;
        token.throwIfCancelled();
      } finally {
        _protectedCavesAnswer = null;
        _emit((s) => s.copyWith(clearPendingProtectedCaves: true));
      }
      onAsked();
      if (given != null) {
        final send = given.send;
        if (!marksMissing) {
          await _protectedCavesConsent.remember(profile, send: send);
        } else if (given.takeMarksAsComplete) {
          await _protectedCaves.coverage.takeAsComplete();
        }
        _appendLog(
          FtpSyncLogLevel.info,
          '${send ? 'Sending protected caves accepted' : 'Only receiving chosen'}'
          '${marksMissing ? ' for this sync' : ''}',
        );
        if (send) return null;
        return marksMissing
            ? FtpUnsentReason.marksMissing
            : FtpUnsentReason.protectedCaves;
      }
    }
    _appendLog(
      FtpSyncLogLevel.warning,
      'The question about protected caves was not answered: nothing is sent '
      'this time, and the next sync asks again.',
    );
    return marksMissing
        ? FtpUnsentReason.marksMissing
        : FtpUnsentReason.protectedCaves;
  }

  /// Stops the run until the user answers whether [archiveName] may delete
  /// what [preview] counts. Throws [TransferCancelledException] when the run
  /// is cancelled or paused meanwhile.
  Future<bool> _awaitDeletionAnswer(
    String archiveName,
    SyncImportReport preview,
    CancelToken token,
  ) async {
    if (!_attended) {
      _appendLog(
        FtpSyncLogLevel.warning,
        'Importing $archiveName would delete ${preview.deletesApplied} '
        'record(s) on this device. The question was not answered, as the '
        'app is in the background: taken as not now.',
      );
      return false;
    }
    final answer = Completer<bool>();
    _deletionAnswer = answer;
    _appendLog(
      FtpSyncLogLevel.warning,
      'Importing $archiveName would delete ${preview.deletesApplied} '
      'record(s) on this device (and add ${preview.rowsInserted}, change '
      '${preview.rowsUpdated}). Waiting for your answer.',
    );
    _emit(
      (s) => s.copyWith(
        phase: FtpSyncPhase.awaitingConfirmation,
        statusMessage: 'ftp_phase_awaitingConfirmation',
        pendingDeletions: FtpPendingDeletions(
          archiveName: archiveName,
          deletes: preview.deletesApplied,
          inserts: preview.rowsInserted,
          updates: preview.rowsUpdated,
        ),
      ),
    );
    try {
      final apply = await answer.future;
      token.throwIfCancelled();
      return apply;
    } finally {
      _deletionAnswer = null;
      _emit((s) => s.copyWith(clearPendingDeletions: true));
    }
  }

  /// Resumes a previously paused run by triggering a fresh [startDefault].
  /// No-op when not paused.
  Future<void> resume() {
    if (_progress.phase != FtpSyncPhase.paused) {
      return Future<void>.value();
    }
    _appendLog(FtpSyncLogLevel.info, 'Resume requested');
    return startDefault();
  }

  // ---------------------------------------------------------------------
  // Internal flow
  // ---------------------------------------------------------------------

  Future<void> _run(FtpProfile profile, String password) async {
    final completer = Completer<void>();
    _runCompleter = completer;
    final token = CancelToken();
    _cancelToken = token;

    _emit((p0) {
      final now = DateTime.now();
      final previousLog = p0.log;
      final newEntries = <FtpSyncLogEntry>[
        if (previousLog.isNotEmpty)
          FtpSyncLogEntry(
            timestamp: now,
            level: FtpSyncLogLevel.info,
            message: '',
            isSeparator: true,
          ),
        FtpSyncLogEntry(
          timestamp: now,
          level: FtpSyncLogLevel.info,
          message: 'Starting sync to ${profile.displayName} (${profile.host})',
        ),
      ];
      final mergedLog = [...previousLog, ...newEntries];
      return FtpSyncProgress(
        phase: FtpSyncPhase.connecting,
        stepProgress: 0,
        bytesTransferred: 0,
        totalBytes: null,
        currentFileName: null,
        archivesProcessed: 0,
        archivesTotal: 0,
        statusMessage: 'ftp_phase_connecting',
        errorMessage: null,
        startedAt: now,
        updatedAt: now,
        log: mergedLog,
        profileName: profile.displayName,
      );
    });

    // What the run has learnt about the server's archives, kept even when it
    // stops part-way: an archive already imported is not downloaded again
    // by the next run.
    Set<String>? seenSoFar;
    FtpArchiveDeferrals? deferralsSoFar;
    // Made inside the try: the run already shows as connecting, and only the
    // finally below ends it, whatever fails.
    IFtpTransport? openedTransport;
    Directory? workspace;
    try {
      // Cancel and pause drop the connection through the guard, and a link
      // that goes silent fails the run instead of holding it.
      final transport = openedTransport = FtpTransportGuard(
        _transportBuilder(profile),
        cancelToken: token,
        silenceLimit: _silenceLimit,
      );
      final tempDir = workspace = await _syncWorkspace();
      final connectStartedAt = DateTime.now();
      await transport.connect(password: password);
      token.throwIfCancelled();
      _appendLog(FtpSyncLogLevel.info, 'Connected');
      if (profile.protocol == FtpProtocol.sftp) {
        await _logNewlyTrustedHostKey(profile, connectStartedAt);
      }

      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.listing,
          statusMessage: 'ftp_phase_listing',
          stepProgress: 0,
        ),
      );
      final remoteEntries = await transport.listFolder();
      token.throwIfCancelled();

      final seen = await _loadSeenArchives();
      seenSoFar = seen;
      final myDeviceUuid = _currentUser.deviceUuid.value;
      final myDeviceId = myDeviceUuid?.toString().replaceAll('-', '');
      final deviceKeys = _DeviceKeys(
        remoteEntries.map((e) => _deviceIdOf(e.name)).nonNulls,
        myDeviceId,
      );
      // Peer archives left aside because the file is unusable or arrived
      // without its checksum. That is the producer's problem, not a failure
      // of this sync, so the run still completes and only warns.
      final skipped = <String>[];
      // Other problems the finished run's banner must mention.
      final notices = <String>[];
      // Archives that could not be read or imported when last downloaded
      // are not fetched again until something changes — an upload still in
      // progress grows, an abandoned one never does, and an updated app may
      // import what this one could not.
      final appVersion = await _appVersionReader();
      final deferrals = FtpArchiveDeferrals.parse(
        await _readConfig(ConfigKey.ftpUnreadableArchives),
      );
      deferralsSoFar = deferrals;
      final remoteNames = {for (final e in remoteEntries) e.name};
      deferrals.retainOnly(remoteNames);
      final held = <String>{};
      var stillUnreadable = 0;
      for (final e in remoteEntries) {
        if (seen.contains(e.name)) continue;
        final deferral = deferrals.holding(e.name, e.size, appVersion);
        if (deferral == null) continue;
        held.add(e.name);
        if (deferral.reason == FtpDeferralReason.unreadable) {
          stillUnreadable++;
        } else {
          skipped.add(_reportHeldArchive(e.name, deferral, deferrals));
        }
      }
      if (stillUnreadable > 0) {
        _appendLog(
          FtpSyncLogLevel.info,
          'Ignoring $stillUnreadable archive(s) that could not be read last '
          'time and have not changed since',
        );
      }
      final candidates = remoteEntries
          .where(
            (e) =>
                _archiveNameRe.hasMatch(e.name) &&
                !seen.contains(e.name) &&
                !held.contains(e.name),
          )
          .toList();

      // Each archive is a FULL snapshot of its source device's view, so for
      // a given device only the most recent archive needs to be downloaded
      // and imported — older ones from the same device are strictly
      // subsumed.
      final byDevice = <String, List<RemoteFileEntry>>{};
      for (final e in candidates) {
        final deviceId = deviceKeys.of(_deviceIdOf(e.name));
        if (deviceId == null) {
          // Strict filename pattern is enforced on export; anything
          // non-conforming is an alien file we silently ignore.
          continue;
        }
        byDevice.putIfAbsent(deviceId, () => []).add(e);
      }
      final unseen = <RemoteFileEntry>[];
      // deviceId -> names of that device's older, subsumed archives. They are
      // marked seen only AFTER the device's latest archive imports (or is
      // permanently unimportable). Marking them upfront meant a corrupt
      // latest archive stranded valid older snapshots as permanently seen —
      // so once the corrupt one was removed the valid one was never re-tried.
      final supersededByDevice = <String, List<String>>{};
      var supersededCount = 0;
      // A device's newest archive may already be seen — our own upload, or
      // one adopted with a database taken over from another device. Its
      // unseen older siblings are then subsumed too, and must not be imported
      // on their own: one may be an upload cut off half-way, which never
      // imports and would fail every sync from then on.
      //
      // Archive names carry the clock of the phone that made them. One
      // dated after this device's clock, past a margin for ordinary drift,
      // was made under a wrong clock — here or there — so its date says
      // nothing about its age. It never counts as a device's newest, which
      // would hide every correctly dated archive of that device until the
      // wrong date has passed.
      final futureLimit =
          DateTime.now().millisecondsSinceEpoch +
          _clockTolerance.inMilliseconds;
      bool futureDated(String name) => _timestampOf(name) > futureLimit;
      _warnAboutFutureDatedArchives(remoteEntries, futureDated, notices);
      final newestSeenByDevice = <String, int>{};
      for (final e in remoteEntries) {
        if (!seen.contains(e.name) || futureDated(e.name)) continue;
        final deviceId = deviceKeys.of(_deviceIdOf(e.name));
        if (deviceId == null) continue;
        final ts = _timestampOf(e.name);
        if (ts > (newestSeenByDevice[deviceId] ?? -1)) {
          newestSeenByDevice[deviceId] = ts;
        }
      }
      for (final deviceEntry in byDevice.entries) {
        // Oldest first, future-dated archives before all others.
        final group = deviceEntry.value
          ..sort((a, b) {
            final byClock = (futureDated(a.name) ? 0 : 1).compareTo(
              futureDated(b.name) ? 0 : 1,
            );
            return byClock != 0
                ? byClock
                : _timestampOf(a.name).compareTo(_timestampOf(b.name));
          });
        final newestSeen = newestSeenByDevice[deviceEntry.key];
        if (newestSeen != null &&
            !futureDated(group.last.name) &&
            newestSeen > _timestampOf(group.last.name)) {
          seen.addAll(group.map((e) => e.name));
          supersededCount += group.length;
          continue;
        }
        // Every archive is published with its .sha256 sidecar, so one
        // without it is incomplete or damaged and is never imported
        // unchecked. Only those newer than the device's usable archive are
        // reported; older ones are superseded anyway.
        final usable = group
            .where((e) => remoteNames.contains('${e.name}$_sha256Suffix'))
            .toList();
        final newestUsable = usable.isEmpty ? -1 : group.indexOf(usable.last);
        for (var i = newestUsable + 1; i < group.length; i++) {
          final e = group[i];
          skipped.add('${e.name} (no .sha256 checksum file)');
          _appendLog(
            FtpSyncLogLevel.warning,
            'Skipping ${e.name}: it has no .sha256 checksum file beside it, '
            'so it cannot be verified.',
          );
        }
        if (usable.isEmpty) continue;
        unseen.add(usable.last);
        final olders = [for (final e in group.take(newestUsable)) e.name];
        if (olders.isNotEmpty) {
          supersededByDevice[deviceEntry.key] = olders;
          supersededCount += olders.length;
        }
      }
      // Oldest-first: sort ascending by embedded timestamp across devices.
      unseen.sort(
        (a, b) => _timestampOf(a.name).compareTo(_timestampOf(b.name)),
      );
      if (supersededCount > 0) {
        _appendLog(
          FtpSyncLogLevel.info,
          'Skipping $supersededCount superseded archive(s) '
          '(older snapshots from same device)',
        );
      }

      /// Marks [archiveName]'s device's superseded (older) archives as seen.
      /// Called only once the device's latest archive has been dealt with
      /// successfully, so a failed import never strands the older ones.
      void markSupersededSeen(String archiveName) {
        final deviceId = deviceKeys.of(_deviceIdOf(archiveName));
        if (deviceId == null) return;
        final olders = supersededByDevice.remove(deviceId);
        if (olders != null) seen.addAll(olders);
      }

      _appendLog(
        FtpSyncLogLevel.info,
        '${unseen.length} new archive(s) to import of ${remoteEntries.length} on server',
      );

      // Decide whether the local DB has unsynced changes BEFORE we import
      // anything: importing remote archives modifies the DB but must not by
      // itself trigger an upload (otherwise every peer endlessly bounces
      // archives back to the server).
      //
      // Reference timestamp: prefer the embedded timestamp of the newest
      // archive THIS device already has on the server (derived from the
      // filename). This is more reliable than the locally persisted
      // lastUploadAt because (a) it survives reinstall and (b) it prevents
      // peer-imported change_log entries from causing false positives when
      // the change_log is filtered by device_uuid.
      //
      // A reference dated after this device's clock was set by a wrong
      // clock, and no later change could ever pass it: it is ignored, and an
      // own archive with such a date is replaced (and then removed) by this
      // run's upload.
      final ownArchives = myDeviceId == null
          ? const <RemoteFileEntry>[]
          : remoteEntries
                .where((e) => deviceKeys.of(_deviceIdOf(e.name)) == myDeviceId)
                .toList();
      final ownFutureDated = ownArchives
          .where((e) => futureDated(e.name))
          .toList();
      int? serverNewestOwnTs;
      final myRemoteTs = ownArchives
          .where((e) => !futureDated(e.name))
          .map((e) => _timestampOf(e.name));
      if (myRemoteTs.isNotEmpty) {
        serverNewestOwnTs = myRemoteTs.reduce((a, b) => a > b ? a : b);
      }
      var lastUploadAt = await _loadLastUploadAt(profile.profileUuid);
      if (lastUploadAt != null && lastUploadAt > futureLimit) {
        lastUploadAt = null;
      }
      final referenceTs = serverNewestOwnTs ?? lastUploadAt;
      final futureChanges = await _futureDatedLocalChanges(
        myDeviceUuid,
        futureLimit,
      );
      final uploadedFutureChanges = await _loadUploadedFutureChanges(
        profile.profileUuid,
      );
      if (futureChanges.count > 0) {
        final notice =
            '${futureChanges.count} change(s) made on this device are dated '
            'after its clock, up to ${_formatTime(futureChanges.latest!)}: '
            'its clock was wrong when they were made. Until then they win '
            'over any edit of the same records';
        _appendLog(FtpSyncLogLevel.warning, notice);
        notices.add(notice);
      }
      var localChanged =
          await _hasLocalChangesSince(
            referenceTs,
            deviceUuid: myDeviceUuid,
            until: futureLimit,
            uploadedConfigAt: await _loadUploadedSyncedConfigAt(
              profile.profileUuid,
            ),
          ) ||
          futureChanges.count > uploadedFutureChanges;
      if (ownFutureDated.isNotEmpty) {
        localChanged = true;
        _appendLog(
          FtpSyncLogLevel.warning,
          'This device has ${ownFutureDated.length} archive(s) on the server '
          "dated after its clock, which would hide its later uploads from "
          'the other devices. A correctly dated archive replaces them.',
        );
      }
      _appendLog(
        FtpSyncLogLevel.info,
        referenceTs == null
            ? 'No prior upload on server or locally — will upload'
            : 'Local changes since last upload: $localChanged '
                  '(reference: ${serverNewestOwnTs != null ? 'server archive' : 'local record'} '
                  'at ${DateTime.fromMillisecondsSinceEpoch(referenceTs).toLocal()})',
      );

      _emit(
        (s) => s.copyWith(archivesTotal: unseen.length, archivesProcessed: 0),
      );

      // Counts archives whose import phase failed; surfaced at the end
      // so a partial-success run terminates in `failed` instead of
      // misleadingly green-ticked `completed`.
      var importErrors = 0;
      String? firstImportError;
      var importWarnings = 0;

      // A server drops a connection left idle while the user decides about
      // deletions, so the next transfer after an answer starts afresh.
      var reconnectNeeded = false;
      Future<void> reconnectIfNeeded() async {
        if (!reconnectNeeded) return;
        reconnectNeeded = false;
        try {
          await transport.disconnect();
        } catch (e, st) {
          _log.fine('best-effort disconnect before reconnect failed', e, st);
        }
        await transport.connect(password: password);
        token.throwIfCancelled();
      }

      for (var i = 0; i < unseen.length; i++) {
        token.throwIfCancelled();
        final entry = unseen[i];
        final localPath = p.join(tempDir.path, entry.name);
        await reconnectIfNeeded();

        _resetSpeedSamples();
        _emit(
          (s) => s.copyWith(
            phase: FtpSyncPhase.downloading,
            statusMessage: 'ftp_phase_downloading',
            currentFileName: entry.name,
            bytesTransferred: 0,
            totalBytes: entry.size > 0 ? entry.size : null,
            stepProgress: 0,
            clearBytesPerSecond: true,
            clearStepEta: true,
          ),
        );
        // Single download attempt by default; increase [maxDownloadAttempts]
        // to retry on size mismatch (e.g. if the transport layer is known
        // to be flaky on a particular platform).
        const maxDownloadAttempts = 1;
        var localSize = 0;
        var attempt = 0;
        String? downloadError;
        while (true) {
          attempt++;
          downloadError = null;
          try {
            final shown = FtpTransferProgressThrottle();
            await transport.downloadFile(
              entry.name,
              File(localPath),
              onProgress: (bytes, total) {
                if (!_progress.isRunning) return;
                final sample = _recordSample(bytes, total);
                if (!shown.admit(bytes, total)) return;
                _emit(
                  (s) => s.copyWith(
                    bytesTransferred: bytes,
                    totalBytes: total,
                    stepProgress: total == null || total == 0
                        ? 0
                        : (bytes / total).clamp(0.0, 1.0),
                    bytesPerSecond: sample.bytesPerSecond,
                    stepEta: sample.eta,
                  ),
                );
              },
              cancelToken: token,
            );
          } on TransferCancelledException {
            rethrow;
          } on FtpConnectionLostException {
            rethrow;
          } catch (e) {
            downloadError = e.toString();
          }
          if (downloadError == null) {
            localSize = await File(localPath).length();
            if (entry.size <= 0 || localSize == entry.size) break;
          }
          if (attempt >= maxDownloadAttempts) break;
          final reason = downloadError ?? '$localSize of ${entry.size} bytes';
          _appendLog(
            FtpSyncLogLevel.warning,
            'Download mismatch on attempt $attempt for '
            '${entry.name} ($reason); retrying…',
          );
          try {
            await File(localPath).delete();
          } catch (e, st) {
            _log.fine('best-effort delete failed: $localPath', e, st);
          }
          _resetSpeedSamples();
        }
        final downloadFailed =
            downloadError != null ||
            (entry.size > 0 && localSize != entry.size);
        if (downloadFailed) {
          final reason =
              downloadError ??
              'size mismatch ($localSize of ${entry.size} bytes after '
                  '$maxDownloadAttempts attempts)';
          importErrors++;
          firstImportError ??= '${entry.name}: $reason';
          _appendLog(
            FtpSyncLogLevel.error,
            'Skipping ${entry.name}: $reason. '
            'Will retry on next sync.',
          );
          // Do NOT mark as seen so the next sync attempt re-downloads it.
          try {
            await File(localPath).delete();
          } catch (e, st) {
            _log.fine('best-effort delete failed: $localPath', e, st);
          }
          _emit((s) => s.copyWith(archivesProcessed: i + 1, stepProgress: 1.0));
          continue;
        }
        _appendLog(
          FtpSyncLogLevel.info,
          'Downloaded ${entry.name} ($localSize bytes, '
          '${_formatBytes(localSize)})',
        );

        // SHA-256 verification: the archive must hash to the value in its
        // sidecar. This catches transport corruption (FTP libraries dropping
        // bytes silently on certain platforms) and corruption-at-rest on the
        // server. An archive whose sidecar cannot be read is skipped, never
        // imported unchecked.
        final sidecarName = '${entry.name}$_sha256Suffix';
        final sidecarPath = p.join(tempDir.path, sidecarName);
        String? rejection;
        try {
          await transport.downloadFile(
            sidecarName,
            File(sidecarPath),
            cancelToken: token,
          );
          final expected = (await File(
            sidecarPath,
          ).readAsString()).trim().toLowerCase();
          final actual = await _sha256OfFile(File(localPath));
          if (expected.length != 64) {
            rejection = 'malformed .sha256 checksum file';
          } else if (expected != actual) {
            rejection =
                'SHA-256 mismatch (expected ${expected.substring(0, 12)}…, '
                'got ${actual.substring(0, 12)}…)';
            // The file itself is damaged: not worth downloading again until
            // it changes.
            deferrals.markUnreadable(entry.name, entry.size);
          }
        } on TransferCancelledException {
          rethrow;
        } on FtpConnectionLostException {
          rethrow;
        } catch (e) {
          rejection = 'could not read its .sha256 checksum file: $e';
        }
        try {
          if (await File(sidecarPath).exists()) {
            await File(sidecarPath).delete();
          }
        } catch (e, st) {
          _log.fine('best-effort delete failed: $sidecarPath', e, st);
        }
        if (rejection != null) {
          skipped.add('${entry.name} ($rejection)');
          _appendLog(
            FtpSyncLogLevel.warning,
            'Skipping ${entry.name}: $rejection. Re-export from the source '
            'device.',
          );
          try {
            await File(localPath).delete();
          } catch (e, st) {
            _log.fine('best-effort delete failed: $localPath', e, st);
          }
          _emit((s) => s.copyWith(archivesProcessed: i + 1, stepProgress: 1.0));
          continue;
        }
        _appendLog(FtpSyncLogLevel.info, 'Verified ${entry.name} SHA-256 OK');

        _emit(
          (s) => s.copyWith(
            phase: FtpSyncPhase.importing,
            statusMessage: 'ftp_phase_importing',
            stepProgress: 0,
          ),
        );
        try {
          SyncImportReport report;
          try {
            report = await _archiveService.importFromZip(
              localPath,
              holdBackDeletions: true,
            );
          } on SyncImportHasDeletionsException catch (held) {
            // Nothing was imported. A one-tap sync must not delete what
            // another device deleted without the user's say: some of those
            // deletions are mistakes, and nothing here brings them back.
            final apply = await _awaitDeletionAnswer(
              entry.name,
              held.preview,
              token,
            );
            reconnectNeeded = true;
            if (!apply) {
              skipped.add('${entry.name} (its deletions were not accepted)');
              _appendLog(
                FtpSyncLogLevel.warning,
                'Left ${entry.name} aside: its deletions were not accepted, '
                'so nothing from it was imported. It is offered again on '
                'the next sync.',
              );
              _emit(
                (s) => s.copyWith(archivesProcessed: i + 1, stepProgress: 1.0),
              );
              try {
                await File(localPath).delete();
              } catch (e, st) {
                _log.fine('best-effort delete failed: $localPath', e, st);
              }
              continue;
            }
            _emit(
              (s) => s.copyWith(
                phase: FtpSyncPhase.importing,
                statusMessage: 'ftp_phase_importing',
              ),
            );
            report = await _archiveService.importFromZip(localPath);
          }
          _appendLog(
            FtpSyncLogLevel.info,
            'Imported ${entry.name}: +${report.rowsInserted} / '
            '~${report.rowsUpdated} / =${report.rowsSkipped}',
          );
          // Held records never stop a run; they wait for the caver.
          if (report.decisionsPending > 0) {
            _appendLog(
              FtpSyncLogLevel.warning,
              '${report.decisionsPending} record(s) from other devices wait '
              'for a decision: Manual sync → Archive sync → Needs a decision',
            );
          }
          importWarnings += report.warnings.length;
          _logImportWarnings(entry.name, report.warnings);
          if (report.filesFailed > 0) {
            // The rows are in, but the files they point to are not. Left
            // unseen, so a later run imports it again; files already
            // written are not extracted twice.
            importErrors++;
            final reason =
                '${report.filesFailed} file(s) could not be written on '
                'this device';
            firstImportError ??= '${entry.name}: $reason';
            final waits = deferrals.markFilesFailed(
              entry.name,
              entry.size,
              appVersion: appVersion,
              detail: reason,
            );
            _appendLog(
              FtpSyncLogLevel.error,
              waits
                  ? 'Imported ${entry.name} without its files again: '
                        '$reason. It is not downloaded again for the next '
                        '${FtpArchiveDeferrals.failedImportSkippedRuns} '
                        'sync(s), unless it changes on the server or the app '
                        'is updated.'
                  : 'Imported ${entry.name} without its files: $reason. It '
                        'will be imported again on the next sync.',
            );
            _emit(
              (s) => s.copyWith(archivesProcessed: i + 1, stepProgress: 1.0),
            );
            try {
              await File(localPath).delete();
            } catch (e, st) {
              _log.fine('best-effort delete failed: $localPath', e, st);
            }
            continue;
          }
        } on TransferCancelledException {
          rethrow;
        } on SyncArchiveSchemaMismatchException catch (e) {
          // Make the message actionable: tell the user the minimum app
          // version they need to update to. We deliberately *do not* mark
          // the archive as seen so a later app upgrade can re-import it.
          _appendLog(
            e.tooNew ? FtpSyncLogLevel.error : FtpSyncLogLevel.warning,
            e.tooNew
                ? 'Cannot import ${entry.name}: archive was produced by a '
                      'newer version of the app '
                      '(v${e.archiveAppVersion ?? '?'}'
                      '${e.archiveAppBuildNumber == null ? '' : '+${e.archiveAppBuildNumber}'}'
                      ', schema ${e.archiveSchemaVersion}). Update the app '
                      'to v${e.archiveAppVersion ?? '?'} or newer to '
                      'continue.'
                : 'Skipping ${entry.name}: archive schema '
                      '${e.archiveSchemaVersion} is older than local schema '
                      '${e.localSchemaVersion}; re-export from the source '
                      'device.',
          );
          // Older archives won't ever import — mark as seen so we stop
          // re-listing them (and its older superseded siblings too, which
          // are older still). Newer archives are left unseen so an updated
          // app imports them, and are not downloaded again until then.
          if (!e.tooNew) {
            seen.add(entry.name);
            markSupersededSeen(entry.name);
          } else {
            final needed = 'v${e.archiveAppVersion ?? '?'}';
            deferrals.markTooNew(
              entry.name,
              entry.size,
              appVersion: appVersion,
              detail: needed,
            );
            skipped.add('${entry.name} (needs app $needed or newer)');
          }
          _emit((s) => s.copyWith(archivesProcessed: i + 1, stepProgress: 1.0));
          try {
            await File(localPath).delete();
          } catch (e, st) {
            _log.fine('best-effort delete failed: $localPath', e, st);
          }
          continue;
        } on FormatException catch (e) {
          // Not a readable sync archive: typically an upload cut off before
          // it finished, which also never got its .sha256 sidecar.
          skipped.add('${entry.name} (not a readable sync archive)');
          deferrals.markUnreadable(entry.name, entry.size);
          _appendLog(
            FtpSyncLogLevel.warning,
            'Skipping ${entry.name}: not a readable sync archive '
            '(${e.message}) — probably an interrupted upload. It is '
            'ignored until the file changes on the server.',
          );
          _emit((s) => s.copyWith(archivesProcessed: i + 1, stepProgress: 1.0));
          try {
            await File(localPath).delete();
          } catch (e, st) {
            _log.fine('best-effort delete failed: $localPath', e, st);
          }
          continue;
        } catch (e) {
          importErrors++;
          firstImportError ??= '${entry.name}: $e';
          _appendLog(
            FtpSyncLogLevel.error,
            'Import failed for ${entry.name}: $e — continuing with next. '
            'It is not downloaded again for the next '
            '${FtpArchiveDeferrals.failedImportSkippedRuns} sync(s), unless '
            'it changes on the server or the app is updated.',
          );
          deferrals.markImportFailed(
            entry.name,
            entry.size,
            appVersion: appVersion,
            detail: '$e',
          );
          // Leave this archive AND its device's superseded siblings unseen so
          // a later run can retry once the source device re-uploads or the
          // corrupt copy is removed.
          _emit((s) => s.copyWith(archivesProcessed: i + 1, stepProgress: 1.0));
          try {
            await File(localPath).delete();
          } catch (e, st) {
            _log.fine('best-effort delete failed: $localPath', e, st);
          }
          continue;
        }
        seen.add(entry.name);
        deferrals.clear(entry.name);
        markSupersededSeen(entry.name);
        _emit((s) => s.copyWith(archivesProcessed: i + 1, stepProgress: 1.0));
        // Best-effort cleanup of the local copy.
        try {
          await File(localPath).delete();
        } catch (e, st) {
          _log.fine('best-effort delete failed: $localPath', e, st);
        }
      }

      token.throwIfCancelled();

      // Decide whether to upload: only if the local DB had unsynced changes
      // *before* the import phase. Pure import-only runs leave the server
      // untouched (matching the 4-quadrant decision matrix).
      final unsent = localChanged
          ? await _reasonNotToSend(
              profile,
              token,
              onAsked: () => reconnectNeeded = true,
            )
          : null;
      if (!localChanged || unsent != null) {
        if (unsent != null) {
          _emit((s) => s.copyWith(unsent: unsent));
        } else {
          _appendLog(
            FtpSyncLogLevel.info,
            'No local changes — skipping archive generation and upload',
          );
        }
        _emit(
          (s) => s.copyWith(
            phase: FtpSyncPhase.finalizing,
            statusMessage: 'ftp_phase_finalizing',
            stepProgress: 0,
            clearCurrentFileName: true,
          ),
        );
        await _saveSeenArchives(seen);
        await _saveDeferrals(deferrals);
        seenSoFar = null;
        deferralsSoFar = null;

        if (importErrors > 0) {
          final summary =
              'Sync finished with $importErrors import error(s); '
              'first: ${firstImportError ?? '<unknown>'}';
          _appendLog(
            FtpSyncLogLevel.error,
            _withWarningCount(summary, importWarnings),
          );
          _emit(
            (s) => s.copyWith(
              phase: FtpSyncPhase.failed,
              statusMessage: 'ftp_sync_failed',
              errorMessage: summary,
              stepProgress: 1.0,
            ),
          );
          return;
        }
        await _markFinished(
          unsent != null
              ? ConfigKey.ftpLastReceivedAt
              : ConfigKey.ftpLastSyncedAt,
        );
        final warning = _runWarning(skipped, notices);
        _emit(
          (s) => s.copyWith(
            phase: FtpSyncPhase.completed,
            statusMessage: unsent != null
                ? 'ftp_phase_completed_not_sent'
                : unseen.isEmpty
                ? 'ftp_phase_completed_nothing'
                : 'ftp_phase_completed_download_only',
            stepProgress: 1.0,
            clearErrorMessage: true,
            warningMessage: warning,
          ),
        );
        _appendLog(
          FtpSyncLogLevel.info,
          _withWarningCount(
            unsent != null
                ? 'Sync finished — downloaded ${unseen.length} archive(s); '
                      'the changes made here were not sent'
                : unseen.isEmpty
                ? 'Sync complete — already in sync, no transfer needed'
                : 'Sync complete — downloaded ${unseen.length} archive(s); no upload needed',
            importWarnings,
          ),
        );
        return;
      }

      // Generate our own archive reflecting the merged state.
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.generatingArchive,
          statusMessage: 'ftp_phase_generating',
          currentFileName: null,
          bytesTransferred: 0,
          clearTotalBytes: true,
          clearCurrentFileName: true,
          stepProgress: 0,
        ),
      );
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      // myDeviceId was resolved before the import loop.
      if (myDeviceId == null) {
        // The archive filename embeds the source device id; per-device
        // dedup on listing depends on that, so we refuse to upload an
        // archive that cannot be attributed to a device.
        _fail('ftp_no_device_uuid');
        return;
      }
      // Filename embeds the device uuid so peers can identify the source
      // device and perform per-device dedup on listing.
      final archiveName = '$_archivePrefix${nowMs}_$myDeviceId$_archiveSuffix';
      // Read before the export, so the archive holds at least this setting.
      final uploadedConfigAt = await _latestSyncedConfigChange(futureLimit);
      final archiveFile = await _archiveService.exportToZip(
        tempDir.path,
        filenameHint: archiveName,
      );
      _appendLog(
        FtpSyncLogLevel.info,
        'Generated ${archiveFile.uri.pathSegments.last} (${_formatBytes(await archiveFile.length())})',
      );

      token.throwIfCancelled();

      final archiveSize = await archiveFile.length();
      _resetSpeedSamples();
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.uploading,
          statusMessage: 'ftp_phase_uploading',
          currentFileName: archiveName,
          bytesTransferred: 0,
          totalBytes: archiveSize,
          stepProgress: 0,
          clearBytesPerSecond: true,
          clearStepEta: true,
        ),
      );
      await reconnectIfNeeded();
      await _deleteOwnLeftovers(transport, remoteEntries, myDeviceId);

      // The SHA-256 sidecar goes up first: peers refuse an archive without
      // one, so it must already be there when the archive appears under its
      // real name. A sidecar without its archive is ignored by everyone.
      final hash = await _sha256OfFile(archiveFile);
      final sidecarName = '$archiveName$_sha256Suffix';
      final sidecarFile = File(p.join(tempDir.path, sidecarName));
      await sidecarFile.writeAsString('$hash\n', flush: true);
      await transport.uploadFile(sidecarFile, sidecarName, cancelToken: token);
      seen.add(sidecarName);
      _appendLog(
        FtpSyncLogLevel.info,
        'Uploaded $sidecarName (${hash.substring(0, 12)}…)',
      );
      try {
        await sidecarFile.delete();
      } catch (e, st) {
        _log.fine(
          'best-effort sidecar delete failed: ${sidecarFile.path}',
          e,
          st,
        );
      }

      final partName = '$archiveName$_partSuffix';
      final shown = FtpTransferProgressThrottle();
      await transport.uploadFile(
        archiveFile,
        partName,
        onProgress: (bytes, total) {
          if (!_progress.isRunning) return;
          final sample = _recordSample(bytes, total);
          if (!shown.admit(bytes, total)) return;
          _emit(
            (s) => s.copyWith(
              bytesTransferred: bytes,
              totalBytes: total,
              stepProgress: total == null || total == 0
                  ? 0
                  : (bytes / total).clamp(0.0, 1.0),
              bytesPerSecond: sample.bytesPerSecond,
              stepEta: sample.eta,
            ),
          );
        },
        cancelToken: token,
      );
      await transport.rename(partName, archiveName);
      seen.add(archiveName);
      _appendLog(FtpSyncLogLevel.info, 'Uploaded $archiveName');
      await _deleteOwnArchivesDatedAfter(
        transport,
        ownArchives,
        remoteNames,
        nowMs,
      );

      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.finalizing,
          statusMessage: 'ftp_phase_finalizing',
          stepProgress: 0,
          clearCurrentFileName: true,
        ),
      );
      await _saveSeenArchives(seen);
      await _saveDeferrals(deferrals);
      seenSoFar = null;
      deferralsSoFar = null;
      await _saveLastUploadAt(
        profile.profileUuid,
        DateTime.now().millisecondsSinceEpoch,
      );
      await _saveUploadedFutureChanges(
        profile.profileUuid,
        futureChanges.count,
      );
      await _saveUploadedSyncedConfigAt(profile.profileUuid, uploadedConfigAt);
      try {
        await archiveFile.delete();
      } catch (e, st) {
        _log.fine(
          'best-effort archive delete failed: ${archiveFile.path}',
          e,
          st,
        );
      }

      if (importErrors > 0) {
        final summary =
            'Sync finished with $importErrors import error(s); '
            'first: ${firstImportError ?? '<unknown>'}';
        _appendLog(
          FtpSyncLogLevel.error,
          _withWarningCount(summary, importWarnings),
        );
        _emit(
          (s) => s.copyWith(
            phase: FtpSyncPhase.failed,
            statusMessage: 'ftp_sync_failed',
            errorMessage: summary,
            stepProgress: 1.0,
          ),
        );
        return;
      }
      await _markFinished(ConfigKey.ftpLastSyncedAt);
      final warning = _runWarning(skipped, notices);
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.completed,
          statusMessage: 'ftp_phase_completed',
          stepProgress: 1.0,
          clearErrorMessage: true,
          warningMessage: warning,
        ),
      );
      _appendLog(
        FtpSyncLogLevel.info,
        _withWarningCount('Sync complete', importWarnings),
      );
    } on TransferCancelledException {
      if (_pauseRequested) {
        _pauseRequested = false;
        _appendLog(FtpSyncLogLevel.info, 'Sync paused');
        _emit(
          (s) => s.copyWith(
            phase: FtpSyncPhase.paused,
            statusMessage: 'ftp_phase_paused',
            clearBytesPerSecond: true,
            clearStepEta: true,
          ),
        );
      } else {
        _appendLog(FtpSyncLogLevel.warning, 'Sync cancelled');
        _emit(
          (s) => s.copyWith(
            phase: FtpSyncPhase.cancelled,
            statusMessage: 'ftp_phase_cancelled',
            clearBytesPerSecond: true,
            clearStepEta: true,
          ),
        );
      }
    } on FtpHostKeyMismatchException catch (e) {
      _appendLog(
        FtpSyncLogLevel.error,
        'Server host key changed: ${e.message}',
      );
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.failed,
          statusMessage: 'ftp_host_key_changed',
          errorMessage: e.message,
        ),
      );
    } on FtpsUnsupportedException {
      _failFtpsUnsupported(profile.displayName);
    } on FtpAuthException catch (e) {
      _appendLog(FtpSyncLogLevel.error, 'Auth failed: ${e.message}');
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.failed,
          statusMessage: 'ftp_auth_failed',
          errorMessage: e.message,
        ),
      );
    } on FtpConnectionLostException catch (e) {
      _appendLog(FtpSyncLogLevel.error, 'Connection lost: ${e.message}');
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.failed,
          statusMessage: 'ftp_connection_lost',
          errorMessage: LocServ.inst.t('ftp_connection_lost_sync', {
            'seconds': '${e.silence.inSeconds}',
          }),
          clearBytesPerSecond: true,
          clearStepEta: true,
        ),
      );
    } on FtpTransportException catch (e) {
      _appendLog(FtpSyncLogLevel.error, 'Transport error: ${e.message}');
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.failed,
          statusMessage: 'ftp_connection_failed',
          errorMessage: e.message,
        ),
      );
    } catch (e, st) {
      _log.warning('Unexpected sync failure: $e\n$st');
      _appendLog(FtpSyncLogLevel.error, 'Unexpected error: $e');
      _emit(
        (s) => s.copyWith(
          phase: FtpSyncPhase.failed,
          statusMessage: 'ftp_sync_failed',
          errorMessage: e.toString(),
        ),
      );
    } finally {
      try {
        await openedTransport?.disconnect();
      } catch (e, st) {
        _log.fine('best-effort transport.disconnect failed', e, st);
      }
      await _keepWhatTheRunLearnt(seenSoFar, deferralsSoFar);
      // Every way out of the run, failed and cancelled ones included, leaves
      // no downloaded archive or half-made upload in the temporary files.
      try {
        await workspace?.delete(recursive: true);
      } catch (e, st) {
        _log.fine(
          'best-effort tempDir delete failed: ${workspace?.path}',
          e,
          st,
        );
      }
      _cancelToken = null;
      _runCompleter = null;
      // Listeners on [isRunning] learn here that the run is over.
      if (!_disposed) notifyListeners();
      if (!completer.isCompleted) completer.complete();
    }
  }

  /// A host key recorded during this connection was trusted without asking,
  /// so the log is where the user can compare it with the server's.
  Future<void> _logNewlyTrustedHostKey(
    FtpProfile profile,
    DateTime connectStartedAt,
  ) async {
    try {
      final key = await _hostKeys.read(profile.profileUuid);
      if (key == null || key.recordedAt.isBefore(connectStartedAt)) return;
      _appendLog(
        FtpSyncLogLevel.warning,
        'First connection to ${key.endpoint}: trusted its host key '
        '${key.display}. Compare it with the fingerprint from the server '
        'administrator; later connections must present the same key.',
      );
    } catch (e, st) {
      _log.fine('could not read the recorded host key', e, st);
    }
  }

  // ---------------------------------------------------------------------
  // Persistence of the "seen archives" set
  // ---------------------------------------------------------------------

  Future<Set<String>> _loadSeenArchives() async {
    final raw = await _readConfig(ConfigKey.ftpSeenArchives);
    if (raw == null || raw.isEmpty) return <String>{};
    return raw.split('\n').where((s) => s.isNotEmpty).toSet();
  }

  /// Saves the seen set and deferrals of a run that ended before saving
  /// them itself. Best-effort: the run has already failed or stopped, and
  /// the database may have been replaced and closed meanwhile.
  Future<void> _keepWhatTheRunLearnt(
    Set<String>? seen,
    FtpArchiveDeferrals? deferrals,
  ) async {
    try {
      if (seen != null) await _saveSeenArchives(seen);
      if (deferrals != null) await _saveDeferrals(deferrals);
    } catch (e, st) {
      _log.warning('could not save the archives this run saw', e, st);
    }
  }

  Future<void> _saveSeenArchives(Set<String> seen) async {
    // Keep only the most recent 500 entries to avoid unbounded growth.
    final sorted = seen.toList()
      ..sort((a, b) => _timestampOf(b).compareTo(_timestampOf(a)));
    final trimmed = sorted.take(500).toList();
    await _writeConfig(ConfigKey.ftpSeenArchives, trimmed.join('\n'));
  }

  /// Removes what an earlier upload from this device left behind when it was
  /// cut off: `.part` files, and `.sha256` sidecars whose archive never got
  /// its real name. Only one sync runs at a time on a device, so none of
  /// them can still be in progress. Best-effort.
  Future<void> _deleteOwnLeftovers(
    IFtpTransport transport,
    List<RemoteFileEntry> remoteEntries,
    String deviceId,
  ) async {
    final names = {for (final e in remoteEntries) e.name};
    for (final e in remoteEntries) {
      final String archive;
      if (e.name.endsWith(_partSuffix)) {
        archive = e.name.substring(0, e.name.length - _partSuffix.length);
      } else if (e.name.endsWith(_sha256Suffix)) {
        archive = e.name.substring(0, e.name.length - _sha256Suffix.length);
        if (names.contains(archive)) continue;
      } else {
        continue;
      }
      if (_deviceIdOf(archive) != deviceId) continue;
      try {
        await transport.deleteFile(e.name);
        _appendLog(FtpSyncLogLevel.info, 'Removed leftover upload ${e.name}');
      } on TransferCancelledException {
        rethrow;
      } on FtpConnectionLostException {
        rethrow;
      } catch (err) {
        _appendLog(
          FtpSyncLogLevel.warning,
          'Could not remove leftover upload ${e.name}: $err',
        );
      }
    }
  }

  Future<void> _saveDeferrals(FtpArchiveDeferrals deferrals) =>
      _writeConfig(ConfigKey.ftpUnreadableArchives, deferrals.serialize());

  /// Logs why [name] is not downloaded this time, counts the run against a
  /// failed import's wait, and returns the archive's entry for the banner.
  String _reportHeldArchive(
    String name,
    FtpArchiveDeferral deferral,
    FtpArchiveDeferrals deferrals,
  ) {
    if (deferral.reason == FtpDeferralReason.tooNew) {
      _appendLog(
        FtpSyncLogLevel.warning,
        'Not downloading $name again: it was made by a newer version of the '
        'app (${deferral.detail}). It is tried again once this app is '
        'updated.',
      );
      return '$name (needs app ${deferral.detail} or newer)';
    }
    final left = deferrals.countSkippedRun(name);
    _appendLog(
      FtpSyncLogLevel.warning,
      'Not downloading $name again: its import failed (${deferral.detail}). '
      '${left == 0 ? 'It is tried again on the next sync' : 'It is tried again in ${left + 1} sync(s)'}'
      ', or as soon as it changes on the server or the app is updated.',
    );
    return '$name (import failed earlier)';
  }

  /// The running app, as far as deciding whether an archive it could not
  /// import deserves another try: a new version may import it.
  static Future<String> _defaultAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return '${info.version}+${info.buildNumber}/$kSyncArchiveDbSchemaVersion';
    } catch (_) {
      return 'schema $kSyncArchiveDbSchemaVersion';
    }
  }

  /// The finished run's banner when archives were left aside or [notices]
  /// were raised, or null.
  String? _runWarning(List<String> skipped, List<String> notices) {
    final parts = [
      if (skipped.isNotEmpty)
        'Skipped ${skipped.length} archive(s) on the server: '
            '${skipped.join('; ')}',
      ...notices,
    ];
    if (parts.isEmpty) return null;
    final summary = parts.join('. ');
    _appendLog(FtpSyncLogLevel.warning, summary);
    return summary;
  }

  /// Archives dated after this device's clock mean a phone's clock is or
  /// was wrong — this one's or theirs — which also skews which edit wins a
  /// conflict, so the user is told to check.
  void _warnAboutFutureDatedArchives(
    List<RemoteFileEntry> remoteEntries,
    bool Function(String name) futureDated,
    List<String> notices,
  ) {
    final dated = [
      for (final e in remoteEntries)
        if (_archiveNameRe.hasMatch(e.name) && futureDated(e.name))
          _timestampOf(e.name),
    ];
    if (dated.isEmpty) return;
    final latest = dated.reduce((a, b) => a > b ? a : b);
    final notice =
        '${dated.length} archive(s) on the server are dated after this '
        "device's clock (latest ${_formatTime(latest)}, now "
        '${_formatTime(DateTime.now().millisecondsSinceEpoch)}): the clock of '
        'this phone or of the phone that made them is or was wrong. Check '
        'the date and time in the phone settings';
    _appendLog(FtpSyncLogLevel.warning, notice);
    notices.add(notice);
  }

  static String _formatTime(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms).toLocal().toString();

  /// [line] with the run's import-warning count appended. The count is kept
  /// out of the banner: some warnings, such as a user matched by name,
  /// come with nearly every import and would turn every run orange.
  static String _withWarningCount(String line, int importWarnings) =>
      importWarnings == 0
      ? line
      : '$line ($importWarnings import warning(s), listed above)';

  /// Each warning an import reported, so a skipped row or a file that did
  /// not arrive is visible where the sync explains itself. Capped per
  /// archive: a systematic problem repeats one line for every row.
  void _logImportWarnings(String archiveName, List<String> warnings) {
    for (final w in warnings.take(_maxWarningsPerArchive)) {
      _appendLog(FtpSyncLogLevel.warning, '$archiveName: $w');
    }
    final more = warnings.length - _maxWarningsPerArchive;
    if (more > 0) {
      _appendLog(
        FtpSyncLogLevel.warning,
        '$archiveName: $more more warning(s) not shown',
      );
    }
  }

  // ---------------------------------------------------------------------
  // Per-profile last-upload timestamp + change detection
  // ---------------------------------------------------------------------

  /// Returns the wall-clock time (millis) of our most recent successful
  /// upload to [profileUuid], or `null` if we've never uploaded.
  Future<int?> _loadLastUploadAt(String profileUuid) async {
    final raw = await _readConfig(ConfigKey.ftpLastUploadAt);
    return FtpProfileNumbers.decode(raw)[profileUuid];
  }

  Future<void> _saveLastUploadAt(String profileUuid, int timestampMs) async {
    final raw = await _readConfig(ConfigKey.ftpLastUploadAt);
    final map = FtpProfileNumbers.decode(raw);
    map[profileUuid] = timestampMs;
    await _writeConfig(
      ConfigKey.ftpLastUploadAt,
      FtpProfileNumbers.encode(map),
    );
  }

  /// Records now under [key], which tells how the run finished.
  Future<void> _markFinished(String key) =>
      _writeConfig(key, DateTime.now().millisecondsSinceEpoch.toString());

  /// Local-change detector. Uses [change_log.changed_at] as the canonical
  /// "something changed" signal (every repository write produces a row);
  /// this captures inserts, updates *and* tombstoned deletes which a plain
  /// `MAX(updated_at)` scan would miss. Returns true when [lastUploadAt] is
  /// `null` (first run on this device for this profile) so the local state
  /// always lands on the server at least once.
  ///
  /// When [deviceUuid] is provided the query is restricted to rows that
  /// originated on this device, preventing change_log entries imported from
  /// peer archives from causing false-positive "something changed" results.
  ///
  /// Configuration writes leave no change_log row, so the synced settings
  /// are compared by their own timestamps (see [_latestSyncedConfigChange]):
  /// with [uploadedConfigAt], the newest one the last upload carried, when
  /// it is known. An imported stamp keeps the peer's clock, and one from a
  /// clock running ahead would stay newer than every upload until this
  /// clock passed it. Without it, as after an update from a build that did
  /// not record it, the newest stamp is compared with [lastUploadAt].
  ///
  /// Changes dated after [until] are left to [_futureDatedLocalChanges]:
  /// they would pass any reference, and trigger an upload on every run.
  Future<bool> _hasLocalChangesSince(
    int? lastUploadAt, {
    Uuid? deviceUuid,
    required int until,
    int? uploadedConfigAt,
  }) async {
    if (lastUploadAt == null) return true;
    final config = await _latestSyncedConfigChange(until);
    if (uploadedConfigAt != null
        ? config != uploadedConfigAt
        : config != null && config > lastUploadAt) {
      return true;
    }
    final List<Variable<Object>> vars;
    final String sql;
    if (deviceUuid != null) {
      sql =
          'SELECT MAX(changed_at) AS m FROM change_log '
          'WHERE device_uuid = ? AND changed_at <= ?';
      vars = [Variable<Uint8List>(deviceUuid.bytes), Variable<int>(until)];
    } else {
      sql = 'SELECT MAX(changed_at) AS m FROM change_log WHERE changed_at <= ?';
      vars = [Variable<int>(until)];
    }
    final rows = await _db.customSelect(sql, variables: vars).get();
    if (rows.isEmpty) return false;
    final m = rows.first.data['m'] as int?;
    if (m == null) return false;
    return m > lastUploadAt;
  }

  /// Newest write, dated no later than [until], to a configuration row that
  /// travels in the archive: the same rows the archive export takes, so a
  /// device-only setting never causes an upload. The rows carry no device,
  /// and an imported setting keeps the writing peer's time, so a setting
  /// changed elsewhere makes this device upload once, on the run after it
  /// arrived: one archive too many, never a change left behind.
  ///
  /// `created_at` stands in for a missing `updated_at`, as in the merge. A
  /// legacy value in seconds is far below any millisecond reference and
  /// never counts.
  Future<int?> _latestSyncedConfigChange(int until) async {
    final keys = ConfigKey.synced.toList();
    final row = await _db
        .customSelect(
          'SELECT MAX(COALESCE(updated_at, created_at)) AS m '
          'FROM configurations '
          'WHERE is_synced = 1 '
          'AND title IN (${List.filled(keys.length, '?').join(', ')}) '
          'AND COALESCE(updated_at, created_at) <= ?',
          variables: [
            for (final k in keys) Variable<String>(k),
            Variable<int>(until),
          ],
        )
        .getSingle();
    return row.data['m'] as int?;
  }

  /// This device's changes dated after [after]: made under a clock that ran
  /// ahead. Their number, compared with the number already uploaded, is
  /// what tells whether one of them still needs uploading.
  Future<({int count, int? latest})> _futureDatedLocalChanges(
    Uuid? deviceUuid,
    int after,
  ) async {
    final row = await _db
        .customSelect(
          'SELECT COUNT(*) AS n, MAX(changed_at) AS m FROM change_log '
          'WHERE changed_at > ?'
          '${deviceUuid == null ? '' : ' AND device_uuid = ?'}',
          variables: [
            Variable<int>(after),
            if (deviceUuid != null) Variable<Uint8List>(deviceUuid.bytes),
          ],
        )
        .getSingle();
    return (count: row.data['n'] as int? ?? 0, latest: row.data['m'] as int?);
  }

  Future<int> _loadUploadedFutureChanges(String profileUuid) async {
    final raw = await _readConfig(ConfigKey.ftpUploadedFutureChanges);
    return FtpProfileNumbers.decode(raw)[profileUuid] ?? 0;
  }

  Future<void> _saveUploadedFutureChanges(String profileUuid, int n) async {
    final raw = await _readConfig(ConfigKey.ftpUploadedFutureChanges);
    final map = FtpProfileNumbers.decode(raw);
    map[profileUuid] = n;
    await _writeConfig(
      ConfigKey.ftpUploadedFutureChanges,
      FtpProfileNumbers.encode(map),
    );
  }

  Future<int?> _loadUploadedSyncedConfigAt(String profileUuid) async {
    final raw = await _readConfig(ConfigKey.ftpUploadedSyncedConfigAt);
    return FtpProfileNumbers.decode(raw)[profileUuid];
  }

  /// A [stamp] of null, an archive without synced settings, removes the
  /// entry, and the gate compares a setting that appears later with the
  /// upload time instead.
  Future<void> _saveUploadedSyncedConfigAt(
    String profileUuid,
    int? stamp,
  ) async {
    final raw = await _readConfig(ConfigKey.ftpUploadedSyncedConfigAt);
    final map = FtpProfileNumbers.decode(raw);
    if (stamp == null) {
      map.remove(profileUuid);
    } else {
      map[profileUuid] = stamp;
    }
    await _writeConfig(
      ConfigKey.ftpUploadedSyncedConfigAt,
      FtpProfileNumbers.encode(map),
    );
  }

  /// Removes this device's archives named after [uploadedTs], the archive
  /// just uploaded. Their dates came from a wrong clock — this phone's then
  /// or now — and other devices take the newest name for its newest
  /// snapshot, so they would hide the upload. The upload holds everything
  /// they held. Best-effort.
  Future<void> _deleteOwnArchivesDatedAfter(
    IFtpTransport transport,
    List<RemoteFileEntry> ownArchives,
    Set<String> remoteNames,
    int uploadedTs,
  ) async {
    for (final e in ownArchives) {
      if (_timestampOf(e.name) <= uploadedTs) continue;
      for (final name in [e.name, '${e.name}$_sha256Suffix']) {
        if (!remoteNames.contains(name)) continue;
        try {
          await transport.deleteFile(name);
          _appendLog(
            FtpSyncLogLevel.info,
            'Removed $name, dated after this upload',
          );
        } catch (err) {
          _appendLog(
            FtpSyncLogLevel.warning,
            'Could not remove $name, dated after this upload: $err',
          );
        }
      }
    }
  }

  Future<String?> _readConfig(String key) async {
    final rows = await _db
        .customSelect(
          'SELECT value FROM configurations WHERE title = ? LIMIT 1',
          variables: [Variable<String>(key)],
        )
        .get();
    if (rows.isEmpty) return null;
    return rows.first.data['value'] as String?;
  }

  Future<void> _writeConfig(String key, String value) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.customStatement(
      'INSERT INTO configurations (title, value, created_at, updated_at) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT(title) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      [key, value, now, now],
    );
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

  /// Parses the millisecond timestamp embedded in an archive filename. Unknown
  /// formats sort as 0 so they are treated as oldest (rare).
  ///
  /// A `.sha256` sidecar inherits its base archive's timestamp so the
  /// seen-set trim in [_saveSeenArchives] evicts the pair together —
  /// sidecars used to sort as 0 and were always evicted first, causing
  /// pointless re-downloads on every later sync.
  int _timestampOf(String archiveName) {
    final base = archiveName.endsWith('.sha256')
        ? archiveName.substring(0, archiveName.length - '.sha256'.length)
        : archiveName;
    final m = _archiveNameRe.firstMatch(base);
    if (m == null) return 0;
    return int.tryParse(m.group(1) ?? '0') ?? 0;
  }

  /// Test hook for the eviction-ordering logic above.
  @visibleForTesting
  int timestampOfArchiveName(String archiveName) => _timestampOf(archiveName);

  /// Extracts the source-device identifier from an archive filename
  /// (`speleo_loc_sync_<ts>_<deviceId>.zip`), lower-cased. Returns `null`
  /// only when the filename does not match the strict pattern (those
  /// archives are filtered out before this is called).
  String? _deviceIdOf(String archiveName) {
    final m = _archiveNameRe.firstMatch(archiveName);
    return m?.group(2)?.toLowerCase();
  }

  Future<Directory> _syncWorkspace() async {
    final base = await getTemporaryDirectory();
    final dir = Directory(
      p.join(
        base.path,
        'speleo_loc_ftp_sync_${DateTime.now().millisecondsSinceEpoch}',
      ),
    );
    await dir.create(recursive: true);
    return dir;
  }

  /// Replacing the database rebuilds the provider and disposes this
  /// controller; a run already under way still reports when it ends.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _emit(FtpSyncProgress Function(FtpSyncProgress previous) mutate) {
    _progress = mutate(_progress);
    if (!_disposed) notifyListeners();
  }

  void _appendLog(FtpSyncLogLevel level, String message) {
    final entry = FtpSyncLogEntry(
      timestamp: DateTime.now(),
      level: level,
      message: message,
    );
    final nextLog = [..._progress.log, entry];
    if (nextLog.length > _maxLogEntries) {
      nextLog.removeRange(0, nextLog.length - _maxLogEntries);
    }
    _emit((s) => s.copyWith(log: nextLog));
    _log.info('[sync] ${level.name}: $message');
  }

  void _failFtpsUnsupported(String profileName) {
    _appendLog(FtpSyncLogLevel.error, const FtpsUnsupportedException().message);
    _emit(
      (s) => s.copyWith(
        phase: FtpSyncPhase.failed,
        statusMessage: 'ftp_ftps_unsupported',
        errorMessage: LocServ.inst.t('ftp_ftps_unsupported_sync'),
        startedAt: DateTime.now(),
        profileName: profileName,
      ),
    );
  }

  void _fail(String messageKey) {
    _emit(
      (s) => s.copyWith(
        phase: FtpSyncPhase.failed,
        statusMessage: messageKey,
        errorMessage: messageKey,
        startedAt: DateTime.now(),
        profileName: null,
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  /// Streams [file] through SHA-256 and returns the lowercase hex digest.
  static Future<String> _sha256OfFile(File file) async {
    final digest = await file.openRead().transform(sha256).single;
    return digest.toString();
  }

  // ---------------------------------------------------------------------
  // Speed / ETA tracking for the current file transfer
  // ---------------------------------------------------------------------

  void _resetSpeedSamples() {
    _speedSamples.clear();
  }

  /// Records a progress sample and returns the derived speed/ETA for the
  /// current step. Uses a rolling window of the last few samples to smooth
  /// out momentary bursts/stalls.
  _SpeedSample _recordSample(int bytes, int? total) {
    final now = DateTime.now();
    _speedSamples.add(_SpeedSample(timestamp: now, bytes: bytes));
    if (_speedSamples.length > _maxSpeedSamples) {
      _speedSamples.removeAt(0);
    }
    double? bps;
    Duration? eta;
    if (_speedSamples.length >= 2) {
      final first = _speedSamples.first;
      final last = _speedSamples.last;
      final elapsedMs = last.timestamp
          .difference(first.timestamp)
          .inMilliseconds;
      if (elapsedMs > 0) {
        bps = (last.bytes - first.bytes) * 1000 / elapsedMs;
        if (total != null && total > 0 && bps > 0) {
          final remaining = total - bytes;
          if (remaining > 0) {
            eta = Duration(milliseconds: (remaining / bps * 1000).round());
          } else {
            eta = Duration.zero;
          }
        }
      }
    }
    return _SpeedSample(
      timestamp: now,
      bytes: bytes,
      bytesPerSecond: bps,
      eta: eta,
    );
  }
}

/// Rolling-window speed sample used by [FtpSyncController] to smooth the
/// per-step throughput readout.
class _SpeedSample {
  final DateTime timestamp;
  final int bytes;
  final double? bytesPerSecond;
  final Duration? eta;

  const _SpeedSample({
    required this.timestamp,
    required this.bytes,
    this.bytesPerSecond,
    this.eta,
  });
}

/// Groups archive device ids so one device's archives share a key.
///
/// Older apps named archives with only the first 8 hex digits of the device
/// uuid — about a minute of its creation time, so devices set up together
/// can share them. A short id is therefore merged into a full one only when
/// exactly one full id in view starts with it; otherwise it stays a key of
/// its own, as it always was.
class _DeviceKeys {
  _DeviceKeys(Iterable<String> ids, String? ownId)
    : _fullIds = {
        for (final id in ids)
          if (id.length > _legacyLength) id,
        ?ownId,
      };

  static const _legacyLength = 8;
  final Set<String> _fullIds;

  String? of(String? id) {
    if (id == null || id.length != _legacyLength) return id;
    final matches = _fullIds.where((f) => f.startsWith(id));
    return matches.length == 1 ? matches.single : id;
  }
}
