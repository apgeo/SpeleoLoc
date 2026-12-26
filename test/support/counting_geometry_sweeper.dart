import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_sweeper.dart';

/// Counts how often the cached cave geometry was to be swept.
class CountingGeometrySweeper extends Fake implements CaveGeometrySweeper {
  int sweeps = 0;

  @override
  Future<void> sweep() async => sweeps++;
}
