import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/utils/constants.dart';

/// Where the caver wants ground for the 3D terrain view to come from, backed
/// by the `configurations` table.
class GroundWishNotifier extends AsyncNotifier<GroundWish> {
  @override
  Future<GroundWish> build() async => GroundWish.of(
    await ref
        .watch(configurationRepositoryProvider)
        .readString(terrainGroundWishKey),
  );

  Future<void> set(GroundWish wish) async {
    state = AsyncData(wish);
    await ref
        .read(configurationRepositoryProvider)
        .writeString(terrainGroundWishKey, wish.name);
  }
}

final groundWishProvider =
    AsyncNotifierProvider<GroundWishNotifier, GroundWish>(
      GroundWishNotifier.new,
    );
