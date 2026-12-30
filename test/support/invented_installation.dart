import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_http.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_session.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/services/silexgis/silexgis_transfer_api.dart';

/// An invented installation that signs its caver in and tells which ground it
/// has, and nothing else.
class InventedInstallation {
  InventedInstallation({
    this.uuid = 'p-1',
    this.name = 'Clubul Speo Example',
    this.address = 'https://club.example.org',
  });

  final String uuid;
  final String name;
  final String address;

  late final profile = SilexgisProfile(
    profileUuid: uuid,
    displayName: name,
    baseUrl: address,
    accountEmail: 'caver@example.org',
  );

  bool signedIn = true;
  bool reachable = true;

  /// Whether its capabilities name the feature.
  bool announces = true;

  /// Answers nothing until then.
  Future<void>? delay;

  /// The entries of its list, as it sends them.
  List<Map<String, Object?>> grounds = [ground()];

  static Map<String, Object?> ground({
    String id = 'g-1',
    String version = 'v-1',
    String? url,
    double offset = 0,
    bool isDrawn = false,
    String? attribution = 'Invented region model',
    String? licence = 'Free for any use',
  }) => {
    'id': id,
    'url': url ?? '/terrain/builds/$id/',
    'version': version,
    'surveyHeightOffsetM': offset,
    'isDrawn': isDrawn,
    'attribution': ?attribution,
    'licence': ?licence,
  };

  final List<Uri> asked = [];

  late final http.Client client = MockClient((request) async {
    asked.add(request.url);
    await delay;
    if (!reachable) throw http.ClientException('no route to host');
    final path = request.url.path;
    if (path.endsWith('/token')) {
      return _json({
        'access_token': 'invented-access',
        'refresh_token': 'invented-refresh-2',
        'expires_in': 900,
        'token_type': 'Bearer',
      });
    }
    if (request.headers['authorization'] != 'Bearer invented-access') {
      return http.Response('', 401);
    }
    if (path.endsWith(SilexgisContract.capabilitiesPath)) {
      return _json({
        'features': [
          SilexgisContract.featureDownload,
          if (announces) SilexgisContract.featureTerrainGround,
        ],
      });
    }
    if (path.endsWith(SilexgisContract.terrainPath)) {
      return _json({'grounds': grounds});
    }
    return http.Response('', 404);
  });

  static http.Response _json(Map<String, Object?> body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );

  SilexgisSession session() {
    final auth = SilexgisAuthService(
      baseUri: profile.baseUri,
      profileUuid: uuid,
      store: _tokens,
      client: client,
      refreshRetryPause: Duration.zero,
    );
    final http = SilexgisHttp(
      baseUri: profile.baseUri,
      tokens: auth,
      client: client,
    );
    return SilexgisSession(
      auth: auth,
      api: SilexgisSyncApi(http),
      transfers: SilexgisTransferApi(http),
    );
  }

  SilexgisRefreshTokenStore get _tokens {
    final store = InMemoryRefreshTokenStore();
    if (signedIn) store.write(uuid, 'invented-refresh').ignore();
    return store;
  }
}
