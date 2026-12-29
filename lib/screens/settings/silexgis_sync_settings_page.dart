import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/silexgis_after_sync_hint.dart';
import 'package:speleoloc/screens/settings/silexgis_files_card.dart';
import 'package:speleoloc/screens/settings/silexgis_mobile_data_dialog.dart';
import 'package:speleoloc/screens/settings/silexgis_served_parts_card.dart';
import 'package:speleoloc/screens/settings/silexgis_two_factor_dialog.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_tokens.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_set.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_address.dart';
import 'package:speleoloc/services/silexgis/silexgis_session.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/uuid.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/protected_caves/silexgis_protected_caves_note.dart';
import 'package:speleoloc/widgets/protected_caves/silexgis_protected_caves_question.dart';
import 'package:speleoloc/widgets/silexgis_place_code_settings_warning.dart';
import 'package:speleoloc/widgets/silexgis_server_text.dart';
import 'package:speleoloc/widgets/silexgis_sync_report_card.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Configures the club's SilexGIS installation, and runs a sync.
///
/// Everything here is optional. With nothing configured the page shows an
/// invitation and the rest of the application is untouched — the local
/// database is the source of truth whether a server exists or not.
class SilexgisSyncSettingsPage extends ConsumerStatefulWidget {
  const SilexgisSyncSettingsPage({super.key});

  @override
  ConsumerState<SilexgisSyncSettingsPage> createState() =>
      _SilexgisSyncSettingsPageState();
}

class _SilexgisSyncSettingsPageState
    extends ConsumerState<SilexgisSyncSettingsPage>
    with AppBarMenuMixin<SilexgisSyncSettingsPage> {
  SilexgisProfile? _profile;
  bool _loading = true;

  /// Set when the profile could not be read. The page must not then offer to
  /// add a server, which a missing profile would otherwise look like.
  bool _loadFailed = false;

  /// Forget is removing the profile. A run started meanwhile would sign in
  /// with what is being removed, so none is offered until it is done.
  bool _forgetting = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final SilexgisProfile? profile;
    try {
      profile = await ref
          .read(silexgisProfileRepositoryProvider)
          .getDefaultProfile();
    } catch (e, st) {
      log.warning('reading the SilexGIS profile failed', e, st);
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loading = false;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _profile = profile;
      _loadFailed = false;
      _loading = false;
    });
  }

  void _retry() {
    setState(() {
      _loadFailed = false;
      _loading = true;
    });
    unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    final progress = ref.watch(silexgisSyncControllerProvider).progress;
    // A run records what it learnt in the profile, wherever it was started;
    // the page's copy is read again once it ends.
    ref.listen<bool>(
      silexgisSyncControllerProvider.select((c) => c.progress.isRunning),
      (wasRunning, running) {
        if (wasRunning == true && !running) unawaited(_reload());
      },
    );
    // A run holds the profile it started with and keeps writing its
    // credential and state under it, so nothing that changes the profile
    // or its sign-in is offered until it ends.
    final running = progress.isRunning;
    final profile = _profile;

    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('silexgis_title')),
        actions: [buildAppBarMenuButton()],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? LoadErrorView(onRetry: _retry)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                if (profile == null)
                  _NoServerCard(onAdd: _editProfile)
                else ...<Widget>[
                  _ServerCard(
                    profile: profile,
                    onEdit: running ? null : () => _editProfile(profile),
                    onSignIn: running ? null : () => _signIn(profile),
                    onForget: running || _forgetting
                        ? null
                        : () => _forget(profile),
                  ),
                  const SizedBox(height: 12),
                  _SelectionCard(
                    profile: profile,
                    onChoose: running ? null : () => _chooseSet(profile),
                    onCarryOwnChanged: running
                        ? null
                        : (value) async {
                            await _saveCurrent(
                              profile,
                              (current) =>
                                  current.copyWith(uploadsNewRoots: value),
                            );
                            await _reload();
                          },
                  ),
                  const SizedBox(height: 12),
                  SilexgisFilesCard(
                    profile: profile,
                    onChanged: running
                        ? null
                        : (change) async {
                            await _saveCurrent(profile, change);
                            await _reload();
                          },
                  ),
                  const SizedBox(height: 12),
                  _RunCard(
                    profile: profile,
                    progress: progress,
                    onSync: _forgetting ? null : () => _sync(),
                    onFullRead: _forgetting
                        ? null
                        : () => _sync(fromBeginning: true),
                  ),
                  if (progress.needsAttention) ...<Widget>[
                    const SizedBox(height: 12),
                    SilexgisSyncReportCard(progress: progress),
                  ],
                  SilexgisPlaceCodeSettingsWarning(
                    profileUuid: profile.profileUuid,
                  ),
                  const SizedBox(height: 12),
                  SilexgisServedPartsCard(profile: profile),
                ],
              ],
            ),
    );
  }

  // ------------------------------------------------------------------ actions

  /// Runs the default profile. The questions about mobile data and about
  /// protected caves are asked from here, and an answer the caver chose to remember shows in the settings
  /// once the run is over.
  Future<void> _sync({bool fromBeginning = false}) async {
    await ref
        .read(silexgisSyncControllerProvider)
        .syncDefault(
          fromBeginning: fromBeginning,
          decider: SilexgisMobileDataDialogDecider(
            () => mounted ? context : null,
          ),
          protectedCaves: SilexgisProtectedCavesDialogDecider(
            () => mounted ? context : null,
          ),
        );
    if (mounted) await _reload();
  }

  Future<void> _editProfile([SilexgisProfile? existing]) async {
    final edited = await showDialog<SilexgisProfile>(
      context: context,
      builder: (_) => _ProfileDialog(existing: existing),
    );
    if (edited == null || !mounted) return;
    // The repository drops the old server's sign-in and state on its own;
    // asking here is so the caver is not surprised by the sign-in prompt.
    if (existing != null &&
        !existing.isSameServerAs(edited) &&
        !await _confirmServerChange()) {
      return;
    }
    try {
      if (existing == null) {
        await ref.read(silexgisProfileRepositoryProvider).save(edited);
      } else {
        await _saveCurrent(
          existing,
          (current) => current.copyWith(
            displayName: edited.displayName,
            baseUrl: edited.baseUrl,
          ),
        );
      }
    } on IoException catch (e) {
      if (mounted) SnackBarService.showError(e.message);
    }
    if (mounted) await _reload();
  }

  Future<bool> _confirmServerChange() => _confirm(
    title: LocServ.inst.t('silexgis_server_change_title'),
    body: LocServ.inst.t('silexgis_server_change_body'),
    confirm: LocServ.inst.t('silexgis_server_change_confirm'),
  );

  Future<bool> _confirmAccountChange(String earlierAccount) {
    final names = <String, String>{'account': earlierAccount};
    return _confirm(
      title: LocServ.inst.t('silexgis_account_change_title'),
      body: LocServ.inst.t('silexgis_account_change_body', names),
      confirm: LocServ.inst.t('silexgis_account_change_confirm'),
    );
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String confirm,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(confirm),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  /// Signs in and stores the refresh token. The password is collected here,
  /// posted, and never kept: what is stored is the credential the server hands
  /// back, and it goes to the platform keystore.
  Future<void> _signIn(SilexgisProfile profile) async {
    final credentials = await showDialog<_Credentials>(
      context: context,
      builder: (_) => _SignInDialog(email: profile.accountEmail),
    );
    if (credentials == null || !mounted) return;
    // The repository forgets the earlier account's state on its own once the
    // sign-in succeeds; asking here leaves the caver a chance to send that
    // account's changes first.
    if (profile.isAnotherAccount(credentials.email) &&
        !await _confirmAccountChange(profile.accountEmail)) {
      return;
    }
    if (!mounted) return;

    // The profile's shared sign-in, so a fetch or a run already holding it
    // goes on with the new credential rather than writing its old one back.
    final auth = ref.read(silexgisAuthRegistryProvider).forProfile(profile);
    try {
      var tokens = await _attemptSignIn(auth, credentials);
      if (tokens == null) return;
      if (!tokens.hasOfflineAccess && mounted) {
        // The exchange succeeded and looks healthy; it simply has no refresh
        // token, so the caver would be asked for a password every 15 minutes.
        SnackBarService.showWarning(
          LocServ.inst.t('silexgis_no_offline_access'),
        );
      }
      await _saveCurrent(
        profile,
        (current) => current.copyWith(accountEmail: credentials.email),
      );
      if (!mounted) return;
      SnackBarService.showSuccess(LocServ.inst.t('silexgis_signed_in'));
      await _reload();
    } on SilexgisTokenStoreException {
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('silexgis_sign_in_not_kept'));
      }
    } on SilexgisException catch (e) {
      // What the server said, never a diagnosis this application invented.
      if (mounted) SnackBarService.showError(silexgisFailureText(e));
    }
  }

  /// Saves one change on the stored profile rather than on the page's copy,
  /// which a dialog or a sign-in may have outlived: saving that copy would
  /// undo what was written meanwhile, or bring back a forgotten server.
  Future<void> _saveCurrent(
    SilexgisProfile profile,
    SilexgisProfile Function(SilexgisProfile current) change,
  ) async {
    final repository = ref.read(silexgisProfileRepositoryProvider);
    final current = await repository.find(profile.profileUuid);
    if (current == null) return;
    await repository.save(change(current));
  }

  /// Drives the two-factor exchange when the account asks for one.
  ///
  /// A refused code is asked for again rather than ending the sign-in:
  /// authenticator codes turn over every thirty seconds, so a slip is common,
  /// and starting over from the password would mean waiting for, or asking
  /// for, yet another code.
  Future<SilexgisTokens?> _attemptSignIn(
    SilexgisAuthService auth,
    _Credentials credentials,
  ) async {
    TwoFactorChallenge challenge;
    try {
      return await auth.signIn(
        email: credentials.email,
        password: credentials.password,
      );
    } on TwoFactorRequiredException catch (e) {
      challenge = e.challenge;
    }
    var codeRefused = false;
    while (true) {
      if (!mounted) return null;
      final asked = challenge;
      final code = await showDialog<String>(
        context: context,
        builder: (_) => SilexgisTwoFactorDialog(
          challenge: asked,
          auth: auth,
          codeRefused: codeRefused,
        ),
      );
      if (code == null) return null;
      try {
        return await auth.signIn(
          email: credentials.email,
          password: credentials.password,
          twoFactorCode: code,
          twoFactorCookie: asked.cookie,
        );
      } on TwoFactorRequiredException catch (e) {
        // The half-finished sign-in had lapsed and the password opened a new
        // one; its cookie is the one to carry from here.
        challenge = e.challenge;
      } on SilexgisAuthException catch (e) {
        // `auth.mfa_invalid` leaves the half-finished sign-in open. Any other
        // refusal — a lock after too many tries among them — ends it.
        if (e.code != SilexgisAuthCodes.mfaInvalid) rethrow;
      }
      codeRefused = true;
    }
  }

  /// Lists the sets this account owns and lets the caver pick one.
  Future<void> _chooseSet(SilexgisProfile profile) async {
    final session = SilexgisSession.signedIn(
      profile,
      ref.read(silexgisAuthRegistryProvider),
    );
    try {
      if (!await session.auth.restore()) {
        if (mounted) {
          SnackBarService.showError(LocServ.inst.t('silexgis_sign_in_first'));
        }
        return;
      }
      final sets = await session.api.listSets();
      if (!mounted) return;

      final chosen = await showDialog<SyncSet>(
        context: context,
        builder: (_) => _SetPickerDialog(sets: sets),
      );
      if (chosen == null) return;
      await _saveCurrent(
        profile,
        (current) => current.copyWith(syncSetId: chosen.id),
      );
      if (!mounted) return;
      if (chosen.cavingGroupId == null) {
        // A selection with no caving group refuses every row this account
        // creates, and the refusal names the selection rather than the row.
        SnackBarService.showWarning(LocServ.inst.t('silexgis_set_unbound'));
      }
      await _reload();
    } on SilexgisException catch (e) {
      if (mounted) SnackBarService.showError(silexgisFailureText(e));
    } finally {
      // The session owns its HTTP clients; left open, each pick of a set
      // would keep a connection pool alive.
      session.close();
    }
  }

  Future<void> _forget(SilexgisProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(LocServ.inst.t('silexgis_forget_title')),
        content: Text(LocServ.inst.t('silexgis_forget_body')),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(LocServ.inst.t('silexgis_forget_confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _forgetting = true);
    try {
      await ref
          .read(silexgisProfileRepositoryProvider)
          .delete(profile.profileUuid);
    } finally {
      if (mounted) setState(() => _forgetting = false);
    }
    await _reload();
  }
}

// -----------------------------------------------------------------------------
// Cards
// -----------------------------------------------------------------------------

class _NoServerCard extends StatelessWidget {
  const _NoServerCard({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            LocServ.inst.t('silexgis_none_title'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(LocServ.inst.t('silexgis_none_body')),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: Text(LocServ.inst.t('silexgis_add_server')),
          ),
        ],
      ),
    ),
  );
}

class _ServerCard extends StatelessWidget {
  const _ServerCard({
    required this.profile,
    required this.onEdit,
    required this.onSignIn,
    required this.onForget,
  });

  final SilexgisProfile profile;
  final VoidCallback? onEdit;
  final VoidCallback? onSignIn;
  final VoidCallback? onForget;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: <Widget>[
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: Text(profile.displayName),
          subtitle: Text(
            profile.accountEmail.isEmpty
                ? profile.baseUrl
                : '${profile.baseUrl}\n${profile.accountEmail}',
          ),
          isThreeLine: profile.accountEmail.isNotEmpty,
          trailing: IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: onEdit,
            tooltip: LocServ.inst.t('edit'),
          ),
        ),
        // A profile saved before addresses were checked: every request to it
        // is refused, so say why before the caver meets a failed sign-in.
        if (!SilexgisServerAddress.check(profile.baseUrl).isAccepted)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              LocServ.inst.t('silexgis_url_needs_fixing'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton.icon(
              onPressed: onSignIn,
              icon: const Icon(Icons.login),
              label: Text(LocServ.inst.t('silexgis_sign_in')),
            ),
            TextButton.icon(
              onPressed: onForget,
              icon: const Icon(Icons.delete_outline),
              label: Text(LocServ.inst.t('silexgis_forget')),
            ),
          ],
        ),
        SilexgisProtectedCavesNote(
          key: ValueKey((profile.profileUuid, profile.baseUrl)),
          profile: profile,
        ),
        // The actions are withheld only while a sync runs.
        if (onSignIn == null) const SilexgisAfterSyncHint(),
      ],
    ),
  );
}

class _SelectionCard extends StatelessWidget {
  const _SelectionCard({
    required this.profile,
    required this.onChoose,
    required this.onCarryOwnChanged,
  });

  final SilexgisProfile profile;
  final VoidCallback? onChoose;
  final ValueChanged<bool>? onCarryOwnChanged;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: <Widget>[
        ListTile(
          leading: const Icon(Icons.checklist),
          title: Text(LocServ.inst.t('silexgis_selection')),
          subtitle: Text(
            profile.isReadyToSync
                ? profile.syncSetId!
                : LocServ.inst.t('silexgis_selection_none'),
          ),
          trailing: TextButton(
            onPressed: onChoose,
            child: Text(LocServ.inst.t('choose')),
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.upload_outlined),
          value: profile.uploadsNewRoots,
          onChanged: onCarryOwnChanged,
          title: Text(LocServ.inst.t('silexgis_send_new_caves')),
          subtitle: Text(LocServ.inst.t('silexgis_send_new_caves_desc')),
        ),
        if (onChoose == null) const SilexgisAfterSyncHint(),
      ],
    ),
  );
}

class _RunCard extends StatelessWidget {
  const _RunCard({
    required this.profile,
    required this.progress,
    required this.onSync,
    required this.onFullRead,
  });

  final SilexgisProfile profile;
  final SilexgisSyncProgress progress;

  /// Null while neither may start, which greys both buttons out.
  final VoidCallback? onSync;
  final VoidCallback? onFullRead;

  @override
  Widget build(BuildContext context) {
    final ready = profile.isReadyToSync;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    LocServ.inst.t('silexgis_run'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (progress.isRunning)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            if (progress.message.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                silexgisRunMessage(progress),
                style: TextStyle(
                  color: progress.phase == SilexgisSyncPhase.failed
                      ? Theme.of(context).colorScheme.error
                      : null,
                ),
              ),
            ],
            if (progress.phase == SilexgisSyncPhase.completed) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                LocServ.inst.t('silexgis_counts', <String, String>{
                  'received': '${progress.rowsApplied}',
                  'sent': '${progress.rowsSent}',
                  'removed': '${progress.rowsDeleted}',
                }),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 12),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton.icon(
                  onPressed: ready && !progress.isRunning ? onFullRead : null,
                  icon: const Icon(Icons.refresh),
                  label: Text(LocServ.inst.t('silexgis_full_read')),
                ),
                FilledButton.icon(
                  onPressed: ready && !progress.isRunning ? onSync : null,
                  icon: const Icon(Icons.sync),
                  label: Text(LocServ.inst.t('silexgis_sync_now')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Dialogs
// -----------------------------------------------------------------------------

class _ProfileDialog extends StatefulWidget {
  const _ProfileDialog({this.existing});

  final SilexgisProfile? existing;

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.displayName ?? '',
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.existing?.baseUrl ?? 'https://',
  );
  String? _urlError;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _save() {
    final verdict = SilexgisServerAddress.check(_url.text);
    final address = verdict.address;
    if (address == null) {
      setState(() => _urlError = LocServ.inst.t(_messageFor(verdict.problem)));
      return;
    }
    final existing = widget.existing;
    Navigator.pop(
      context,
      existing == null
          ? SilexgisProfile(
              profileUuid: Uuid.v7().toString(),
              displayName: _name.text.trim(),
              baseUrl: address,
            )
          : existing.copyWith(displayName: _name.text.trim(), baseUrl: address),
    );
  }

  static String _messageFor(SilexgisAddressProblem? problem) =>
      switch (problem) {
        SilexgisAddressProblem.notHttps => 'silexgis_url_not_https',
        SilexgisAddressProblem.extraParts => 'silexgis_url_extra_parts',
        SilexgisAddressProblem.malformed || null => 'silexgis_url_invalid',
      };

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(LocServ.inst.t('silexgis_server')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        TextField(
          controller: _name,
          decoration: InputDecoration(
            labelText: LocServ.inst.t('silexgis_server_name'),
          ),
        ),
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: LocServ.inst.t('silexgis_server_url'),
            errorText: _urlError,
          ),
        ),
      ],
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(LocServ.inst.t('cancel')),
      ),
      FilledButton(onPressed: _save, child: Text(LocServ.inst.t('save'))),
    ],
  );
}

class _Credentials {
  const _Credentials(this.email, this.password);
  final String email;
  final String password;
}

class _SignInDialog extends StatefulWidget {
  const _SignInDialog({required this.email});

  final String email;

  @override
  State<_SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends State<_SignInDialog> {
  late final TextEditingController _email = TextEditingController(
    text: widget.email,
  );
  final TextEditingController _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(LocServ.inst.t('silexgis_sign_in')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: InputDecoration(labelText: LocServ.inst.t('email')),
        ),
        TextField(
          controller: _password,
          obscureText: true,
          decoration: InputDecoration(labelText: LocServ.inst.t('password')),
        ),
      ],
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(LocServ.inst.t('cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          _Credentials(_email.text.trim(), _password.text),
        ),
        child: Text(LocServ.inst.t('silexgis_sign_in')),
      ),
    ],
  );
}

class _SetPickerDialog extends StatelessWidget {
  const _SetPickerDialog({required this.sets});

  final List<SyncSet> sets;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(LocServ.inst.t('silexgis_selection')),
    content: SizedBox(
      width: double.maxFinite,
      child: sets.isEmpty
          ? Text(LocServ.inst.t('silexgis_no_sets'))
          : ListView.builder(
              shrinkWrap: true,
              itemCount: sets.length,
              itemBuilder: (_, i) {
                final set = sets[i];
                return ListTile(
                  title: Text(set.name),
                  subtitle: Text(
                    LocServ.inst.plural(
                      'silexgis_set_roots',
                      set.rootFeatureIds.length,
                      <String, String>{'count': '${set.rootFeatureIds.length}'},
                    ),
                  ),
                  // A selection with no caving group refuses every row this
                  // account creates.
                  trailing: set.cavingGroupId == null
                      ? const Icon(Icons.warning_amber_outlined)
                      : null,
                  onTap: () => Navigator.pop(context, set),
                );
              },
            ),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(LocServ.inst.t('cancel')),
      ),
    ],
  );
}

/// The action a failure names, for the run card to hint at.
extension SilexgisActionLabel on SilexgisAction {
  String get locKey => switch (this) {
    SilexgisAction.retry => 'silexgis_action_retry',
    SilexgisAction.reAuth => 'silexgis_action_reauth',
    SilexgisAction.applyAndResubmit => 'silexgis_action_resubmit',
    SilexgisAction.surfaceToUser => 'silexgis_action_user',
    SilexgisAction.stop => 'silexgis_action_stop',
    SilexgisAction.ignore => 'silexgis_action_ignore',
  };
}
