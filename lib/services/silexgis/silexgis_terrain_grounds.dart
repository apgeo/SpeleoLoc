import 'package:speleoloc/services/silexgis/model/sync_terrain.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_address.dart';
import 'package:speleoloc/services/silexgis/silexgis_session.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Asks the caver's installations which ground they have for a 3D view.
class SilexgisTerrainGrounds {
  SilexgisTerrainGrounds({
    required Future<List<SilexgisProfile>> Function() profiles,
    required SilexgisSessionBuilder sessionBuilder,
    Duration patience = const Duration(seconds: 10),
  }) : _profiles = profiles,
       _sessionBuilder = sessionBuilder,
       _patience = patience;

  static final _log = AppLogger.of('SilexgisTerrainGrounds');

  final Future<List<SilexgisProfile>> Function() _profiles;
  final SilexgisSessionBuilder _sessionBuilder;

  /// How long an installation may take to answer. A screen waits for it.
  final Duration _patience;

  Future<bool> hasServer() async => (await _profiles()).isNotEmpty;

  /// Never throws for an installation that cannot be asked: signed out, out of
  /// reach or talking nonsense, it says nothing about its ground.
  Future<OfferedGrounds> ask() async {
    final profiles = await _profiles();
    final answers = await Future.wait(profiles.map(_answerOf));
    final offered = <String, ServerGround>{};
    final had = <String, Set<String>>{};
    final offsets = <String, double>{};
    for (final (index, grounds) in answers.indexed) {
      if (grounds == null) continue;
      final profile = profiles[index];
      final server = SilexgisServerAddress.identityOf(profile.baseUrl);
      final all = had.putIfAbsent(server, () => {});
      for (final ground in grounds) {
        final origin = ServerGroundOrigin(
          server: server,
          serverName: profile.displayName,
          groundId: ground.id,
          version: ground.version,
        );
        all.add(origin.sourceId);
        offsets[origin.sourceId] = ground.surveyHeightOffsetM;
        final address = addressOf(ground.url, profile.baseUri);
        if (address == null) {
          _log.warning('a ground has an address that cannot be used');
          continue;
        }
        offered.putIfAbsent(
          origin.sourceId,
          () => ServerGround(
            origin: origin,
            address: address,
            isOnServer: _sameHost(address, profile.baseUri),
            heightOffsetM: ground.surveyHeightOffsetM,
            isDrawn: ground.isDrawn,
            attribution: _textOf(ground.attribution),
            licence: _textOf(ground.licence),
          ),
        );
      }
    }
    return OfferedGrounds(
      [...offered.values],
      had: had,
      heightOffsetsM: offsets,
    );
  }

  Future<List<SyncTerrainGround>?> _answerOf(SilexgisProfile profile) async {
    final session = _sessionBuilder(profile);
    try {
      return await _ask(session).timeout(_patience);
    } catch (e, st) {
      _log.info('an installation could not be asked for its ground', e, st);
      return null;
    } finally {
      session.close();
    }
  }

  /// Null when nobody is signed in there.
  static Future<List<SyncTerrainGround>?> _ask(SilexgisSession session) async {
    if (!await session.auth.restore()) return null;
    final capabilities = await session.api.capabilities();
    // It names the feature only while it has ground.
    if (!capabilities.servesTerrainGround) return const [];
    return session.api.terrainGrounds();
  }

  /// Where the tiles lie, ending in a slash: [url] as it stands when it names
  /// a host, else below [base], whose path prefix is kept. Null for an address
  /// no tile may be asked of.
  static Uri? addressOf(String url, Uri base) {
    final given = Uri.tryParse(url);
    if (given == null || given.hasQuery || given.hasFragment) return null;
    final Uri address;
    if (given.hasScheme || given.hasAuthority) {
      address = base.resolveUri(given);
    } else {
      final prefix = base.path.replaceFirst(RegExp(r'/+$'), '');
      final path = given.path.startsWith('/') ? given.path : '/${given.path}';
      address = base.replace(path: '$prefix$path');
    }
    if (address.host.isEmpty ||
        address.userInfo.isNotEmpty ||
        !SilexgisServerAddress.isSecure(address)) {
      return null;
    }
    return address.path.endsWith('/')
        ? address
        : address.replace(path: '${address.path}/');
  }

  static bool _sameHost(Uri a, Uri b) => a.host == b.host && a.port == b.port;

  static String? _textOf(String? text) =>
      text == null || text.trim().isEmpty ? null : text.trim();
}
