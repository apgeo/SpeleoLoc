import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';

/// Keeps what a part planned for each item it sent, and reads it back in a
/// later run, for the parts whose plan is keyed by the item's own `id`.
///
/// The items go again exactly as they went, so only the plan is the part's to
/// keep: what its answers are stored beside.
class SilexgisKeptPlan<P> {
  const SilexgisKeptPlan({required this.toJson, required this.fromJson});

  final Map<String, Object?> Function(P planned) toJson;

  /// Throws a [FormatException] for a record this build cannot read.
  final P Function(Map<String, Object?> json) fromJson;

  /// One entry per item of [sent], in order; null for an item [planned] holds
  /// nothing for.
  List<Object?> keep(List<SyncUploadItem> sent, Map<String, P> planned) =>
      <Object?>[
        for (final item in sent)
          switch (planned[item.toJson()['id']]) {
            final p? => toJson(p),
            null => null,
          },
      ];

  /// Puts what [kept] planned for [items] back into [planned], and returns
  /// the items to send again as they went.
  List<SyncUploadItem> restore(
    List<Map<String, Object?>> items,
    Object? kept,
    Map<String, P> planned,
  ) {
    if (kept is! List || kept.length != items.length) {
      throw const FormatException('not a kept plan');
    }
    final restored = <SyncUploadItem>[];
    for (var i = 0; i < items.length; i++) {
      final id = items[i]['id'];
      final entry = kept[i];
      if (id is! String || (entry != null && entry is! Map)) {
        throw const FormatException('not a kept plan');
      }
      if (entry is Map) {
        planned[id] = fromJson(Map<String, Object?>.from(entry));
      }
      restored.add(SyncUploadStoredItem(items[i]));
    }
    return restored;
  }
}

/// [value] as a kept identifier. Throws a [FormatException] otherwise.
Uuid keptUuid(Object? value) =>
    (value is String ? Uuid.tryParse(value) : null) ??
    (throw const FormatException('not a kept identifier'));

/// [value] as a kept stamp or count, which may be absent. Throws a
/// [FormatException] otherwise.
int? keptInt(Object? value) => switch (value) {
  null => null,
  final int v => v,
  _ => throw const FormatException('not a kept number'),
};

/// [value] as a kept string, which may be absent. Throws a [FormatException]
/// otherwise.
String? keptString(Object? value) => switch (value) {
  null => null,
  final String v => v,
  _ => throw const FormatException('not a kept string'),
};

/// [value] as a kept flag. Throws a [FormatException] otherwise.
bool keptBool(Object? value) => switch (value) {
  final bool v => v,
  _ => throw const FormatException('not a kept flag'),
};
