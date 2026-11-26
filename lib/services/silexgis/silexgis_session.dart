import 'package:speleoloc/services/silexgis/auth/silexgis_auth_registry.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_http.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/services/silexgis/silexgis_transfer_api.dart';

/// Builds the per-installation pieces a conversation with the server needs.
///
/// Injected so a test can drive a whole run against a scripted server without
/// a socket, and so nothing that uses a session learns how a sign-in works.
typedef SilexgisSessionBuilder =
    SilexgisSession Function(SilexgisProfile profile);

/// One installation's client, assembled.
class SilexgisSession {
  const SilexgisSession({
    required this.auth,
    required this.api,
    required this.transfers,
    this.files,
    SilexgisHttp? http,
  }) : _http = http;

  /// A session on the profile's one sign-in, which every other session of
  /// that profile shares.
  factory SilexgisSession.signedIn(
    SilexgisProfile profile,
    SilexgisAuthRegistry signIns,
  ) {
    final auth = signIns.forProfile(profile);
    final http = SilexgisHttp(baseUri: profile.baseUri, tokens: auth);
    return SilexgisSession(
      auth: auth,
      api: SilexgisSyncApi(http),
      transfers: SilexgisTransferApi(http),
      files: SilexgisFileFetcher(baseUri: profile.baseUri),
      http: http,
    );
  }

  final SilexgisAuthService auth;
  final SilexgisSyncApi api;

  /// The resumable transfer routes, for staging file bytes.
  final SilexgisTransferApi transfers;

  /// Opens the signed file addresses the installation hands out. Null in a
  /// session that never fetches a file.
  final SilexgisFileFetcher? files;

  final SilexgisHttp? _http;

  /// Lets go of the connections this session opened. The sign-in stays: it
  /// is the profile's, and other sessions use it.
  void close() {
    files?.close();
    _http?.close();
  }
}
