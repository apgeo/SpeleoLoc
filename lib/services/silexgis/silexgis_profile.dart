import 'dart:convert';

import 'package:speleoloc/services/silexgis/silexgis_server_address.dart';

/// A SilexGIS installation this device is configured to talk to.
///
/// **Its own configuration key, deliberately not a member of the FTP protocol
/// enum.** The FTP-profile *pattern* is the precedent — metadata in the local
/// database, the credential in the platform keystore — but joining the FTP
/// profile list would be a hazard rather than a tidiness: an older build
/// reading a profile whose protocol it does not recognise falls back to plain
/// FTP, and would then try to speak FTP to an HTTPS server, with the caver's
/// stored credential, on whatever host the profile names.
///
/// A server profile is exactly as optional as an FTP profile. Its absence
/// fails soft, and a build with none configured behaves the same as today's in
/// every respect a caver can observe.
class SilexgisProfile {
  const SilexgisProfile({
    required this.profileUuid,
    required this.displayName,
    required this.baseUrl,
    this.accountEmail = '',
    this.syncSetId,
    this.uploadsNewRoots = false,
    this.sendsFiles = true,
    this.filesOnlyOverWifi = true,
    this.asksBeforeMobileData = true,
    this.servedFeatures,
  });

  /// Stable identifier, generated once when the profile is first created. It
  /// is the keystore lookup key for the refresh token, and the key this
  /// device's cursor and row revisions are stored under.
  final String profileUuid;

  /// Human-visible name — "Clubul Speo Example".
  final String displayName;

  /// The installation's base address. Its path prefix, if it has one, is kept:
  /// an installation may sit behind a reverse proxy under a subdirectory.
  final String baseUrl;

  /// The account last signed in as. Shown when the credential lapses and a
  /// password is needed again; **never a credential itself**.
  final String accountEmail;

  /// The sync set this device carries on that installation, once a caver has
  /// chosen one. Null until then, which is a configured-but-idle profile
  /// rather than an error.
  final String? syncSetId;

  /// Whether a cave this device surveyed somewhere the server knows nothing
  /// about may be sent as well.
  ///
  /// Off by default, and the default is the point: a caver who picked the
  /// club's caves to carry would not expect their own survey of an unrelated
  /// cave to be published because a profile happens to be configured. What
  /// travels by default is what the installation already holds, plus what the
  /// caver has since put inside it.
  ///
  /// Turning it on is what makes a genuinely new cave reachable at all. A sync
  /// set names roots, and a root has to exist on the server before it can be
  /// named — so without this a new cave can never get there, and adding it to
  /// the selection is impossible for the same reason.
  final bool uploadsNewRoots;

  /// Whether photos and documents go up at all. Off, a run sends the feature
  /// rows and leaves every documentation file on the device.
  final bool sendsFiles;

  /// Whether file bytes wait for Wi-Fi. What carries no file always goes.
  ///
  /// On by default: a photograph is megabytes, and a caver on a mobile plan
  /// should be asked before a sync spends it.
  final bool filesOnlyOverWifi;

  /// Whether, away from Wi-Fi, the caver is asked to send files over mobile
  /// data rather than having them simply wait. Read only while
  /// [filesOnlyOverWifi] is on.
  final bool asksBeforeMobileData;

  /// The parts the installation named in its capabilities on the last run
  /// that reached it, or null before any did. A record of what was offered
  /// then, for the caver to read — never what a run goes by, which asks
  /// again every time.
  final List<String>? servedFeatures;

  Uri get baseUri => Uri.parse(baseUrl);

  bool get isReadyToSync => syncSetId != null && syncSetId!.isNotEmpty;

  /// Whether [other] still points at the server this profile points at. A
  /// profile that stops doing so has to drop everything the old server issued
  /// — see [unboundFromServer].
  bool isSameServerAs(SilexgisProfile other) =>
      SilexgisServerAddress.sameServer(baseUrl, other.baseUrl);

  /// Whether [email] signs in as another account than the one this profile
  /// last signed in as. No account on either side is not another one, and
  /// letter case and stray spaces do not tell accounts apart: the
  /// installation compares addresses without them.
  bool isAnotherAccount(String email) {
    final current = _accountKey(accountEmail);
    final next = _accountKey(email);
    return current.isNotEmpty && next.isNotEmpty && current != next;
  }

  static String _accountKey(String email) => email.trim().toLowerCase();

  /// This profile once its address names another server.
  ///
  /// Another address may be another installation, so what belonged to the old
  /// one goes: the chosen selection, what it offered, and the account signed
  /// in there. Sending caves surveyed elsewhere goes back to off, because
  /// whether to publish them is decided per installation. The caver's name
  /// for it and the device's own file and network preferences stay.
  SilexgisProfile unboundFromServer() => SilexgisProfile(
    profileUuid: profileUuid,
    displayName: displayName,
    baseUrl: baseUrl,
    sendsFiles: sendsFiles,
    filesOnlyOverWifi: filesOnlyOverWifi,
    asksBeforeMobileData: asksBeforeMobileData,
  );

  SilexgisProfile copyWith({
    String? displayName,
    String? baseUrl,
    String? accountEmail,
    String? syncSetId,
    bool clearSyncSet = false,
    bool? uploadsNewRoots,
    bool? sendsFiles,
    bool? filesOnlyOverWifi,
    bool? asksBeforeMobileData,
    List<String>? servedFeatures,
    bool clearServedFeatures = false,
  }) => SilexgisProfile(
    profileUuid: profileUuid,
    displayName: displayName ?? this.displayName,
    baseUrl: baseUrl ?? this.baseUrl,
    accountEmail: accountEmail ?? this.accountEmail,
    syncSetId: clearSyncSet ? null : (syncSetId ?? this.syncSetId),
    uploadsNewRoots: uploadsNewRoots ?? this.uploadsNewRoots,
    sendsFiles: sendsFiles ?? this.sendsFiles,
    filesOnlyOverWifi: filesOnlyOverWifi ?? this.filesOnlyOverWifi,
    asksBeforeMobileData: asksBeforeMobileData ?? this.asksBeforeMobileData,
    servedFeatures: clearServedFeatures
        ? null
        : (servedFeatures ?? this.servedFeatures),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'profileUuid': profileUuid,
    'displayName': displayName,
    'baseUrl': baseUrl,
    'accountEmail': accountEmail,
    'syncSetId': syncSetId,
    'uploadsNewRoots': uploadsNewRoots,
    'sendsFiles': sendsFiles,
    'filesOnlyOverWifi': filesOnlyOverWifi,
    'asksBeforeMobileData': asksBeforeMobileData,
    'servedFeatures': ?servedFeatures,
  };

  static SilexgisProfile fromJson(Map<String, Object?> json) => SilexgisProfile(
    profileUuid: json['profileUuid']! as String,
    displayName: json['displayName'] as String? ?? '',
    baseUrl: json['baseUrl'] as String? ?? '',
    accountEmail: json['accountEmail'] as String? ?? '',
    syncSetId: json['syncSetId'] as String?,
    uploadsNewRoots: json['uploadsNewRoots'] as bool? ?? false,
    sendsFiles: json['sendsFiles'] as bool? ?? true,
    filesOnlyOverWifi: json['filesOnlyOverWifi'] as bool? ?? true,
    asksBeforeMobileData: json['asksBeforeMobileData'] as bool? ?? true,
    servedFeatures: (json['servedFeatures'] as List?)
        ?.whereType<String>()
        .toList(growable: false),
  );

  String encode() => jsonEncode(toJson());

  static SilexgisProfile decode(String raw) =>
      fromJson(jsonDecode(raw) as Map<String, Object?>);
}
