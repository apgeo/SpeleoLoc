import 'package:speleoloc/data/repositories/configuration_repository.dart';

/// Remembers whether the scanner's torch was last on, so a caver who needs
/// it underground does not have to switch it on again at every scan.
///
/// Kept on this device only: whether a torch is needed depends on where
/// this phone is, not on anything another device should receive.
class ScannerTorchMemory {
  ScannerTorchMemory(this._config);

  static const String configKey = 'scanner_torch_on';

  final IConfigurationRepository _config;

  Future<bool> load() async => await _config.readString(configKey) == 'true';

  Future<void> save(bool on) => _config.writeString(configKey, '$on');
}
