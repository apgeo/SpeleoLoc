import 'package:speleoloc/services/network/network_kind_probe.dart';

/// What the network the device is on means for a download.
enum TerrainNetwork {
  /// Go ahead.
  open,

  /// It may cost money, and the caver keeps files for Wi-Fi: ask first.
  ask,

  none,
}

/// Applies the caver's "only over Wi-Fi" setting to ground downloads.
class TerrainNetworkGate {
  const TerrainNetworkGate({
    required NetworkKindProbe probe,
    required Future<bool> Function() onlyOverWifi,
  }) : _probe = probe,
       _onlyOverWifi = onlyOverWifi;

  final NetworkKindProbe _probe;
  final Future<bool> Function() _onlyOverWifi;

  /// An unknown network is treated as one that may cost.
  Future<TerrainNetwork> current() async {
    final kind = await _probe.current();
    if (kind == NetworkKind.none) return TerrainNetwork.none;
    if (kind.isUnmetered || !await _onlyOverWifi()) return TerrainNetwork.open;
    return TerrainNetwork.ask;
  }
}
