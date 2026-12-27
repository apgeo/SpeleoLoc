import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';

/// Which ground of which SilexGIS installation some tiles were copied from.
/// Kept with the copy, to find out later whether that ground is still there.
class ServerGroundOrigin {
  const ServerGroundOrigin({
    required this.server,
    required this.serverName,
    required this.groundId,
    required this.version,
  });

  /// The installation's address, in the one spelling it is compared by.
  final String server;

  /// What the caver calls the installation.
  final String serverName;
  final String groundId;
  final String version;

  /// Names the source in the names of area files. Another version is another
  /// source as much as another ground or server is: tiles of the two must
  /// never meet in one view, nor in one unfinished download.
  String get sourceId {
    final all = jsonEncode([server, groundId, version]);
    return 'sx${sha256.convert(utf8.encode(all)).toString().substring(0, 20)}';
  }

  Map<String, Object?> toJson() => {
    'server': server,
    'name': serverName,
    'ground': groundId,
    'version': version,
  };

  /// Throws a [FormatException] for anything else than [toJson] gives.
  static ServerGroundOrigin fromJson(Object? json) => switch (json) {
    {
      'server': final String server,
      'name': final String name,
      'ground': final String ground,
      'version': final String version,
    } =>
      ServerGroundOrigin(
        server: server,
        serverName: name,
        groundId: ground,
        version: version,
      ),
    _ => throw const FormatException('not the origin of a ground'),
  };
}

/// Ready-made ground that a SilexGIS installation offers now.
class ServerGround {
  const ServerGround({
    required this.origin,
    required this.address,
    required this.isOnServer,
    this.heightOffsetM = 0,
    this.isDrawn = false,
    this.attribution,
    this.licence,
  });

  final ServerGroundOrigin origin;

  /// The folder of its tiles, ending in a slash.
  final Uri address;

  /// Whether [address] is on the installation's own host, which knows the
  /// caver from signing in, and not on another one it only names.
  final bool isOnServer;

  /// Added to an altitude above sea level before it is drawn against this
  /// ground.
  final double heightOffsetM;

  /// The one the installation itself draws when nobody chooses.
  final bool isDrawn;

  /// Whose heights they are and on what terms, as plain text from the server.
  final String? attribution;
  final String? licence;

  String get sourceId => origin.sourceId;

  /// The site that is asked for the tiles, as a caver would recognise it.
  String get siteName =>
      address.hasPort ? '${address.host}:${address.port}' : address.host;

  /// The installation, then what it says of its sources, if it says anything.
  List<GroundCredit> get credits => [
    (text: origin.serverName, licence: null, link: null),
    if (attribution != null || licence != null)
      (text: attribution ?? siteName, licence: licence, link: null),
  ];
}
