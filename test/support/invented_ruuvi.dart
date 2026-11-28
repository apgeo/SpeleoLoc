import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:speleoloc/services/ruuvi/ruuvi_advertisement_parser.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_scan_service.dart';

/// An invented tag address, for tests of the Ruuvi screens.
const inventedRuuviMac = 'AA:BB:CC:00:11:22';

/// One advertisement of an invented tag. Every sensor value is on by
/// default; pass null to have the tag report it as unavailable.
RuuviSighting inventedRuuviSighting({
  String mac = inventedRuuviMac,
  double? temperatureC = 8.25,
  double? humidityPct = 93.5,
  double? pressureHpa = 912.4,
  int? batteryMv = 2900,
  int? txPowerDbm = 4,
  int? movementCounter = 12,
  int? sequence = 100,
  int rssi = -71,
  DateTime? seenAt,
}) => RuuviSighting(
  advertisement: RuuviAdvertisement(
    temperatureC: temperatureC,
    humidityPct: humidityPct,
    pressureHpa: pressureHpa,
    accelerationXMg: 4,
    accelerationYMg: -8,
    accelerationZMg: 1012,
    batteryMv: batteryMv,
    txPowerDbm: txPowerDbm,
    movementCounter: movementCounter,
    measurementSequence: sequence,
    macAddress: mac,
  ),
  identity: '$ruuviIdentityPrefix$mac',
  device: fbp.BluetoothDevice.fromId(mac),
  rssi: rssi,
  seenAt: seenAt ?? DateTime.now(),
);
