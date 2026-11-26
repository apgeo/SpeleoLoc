import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/place_code/place_code_settings.dart';
import 'package:speleoloc/services/place_code/place_code_settings_comparison.dart';
import 'package:speleoloc/services/place_code/strategies/global_hierarchical_strategy.dart';
import 'package:speleoloc/services/place_code/strategies/per_cave_sequential_strategy.dart';

/// Two copies of the place-code settings are compared on what changes a
/// code, read the way the generator reads them.
void main() {
  const globalDefaults = <String, Object?>{
    'country_code': '',
    'segment_separator': '',
    'cave_place_local_index_width': 4,
  };

  List<PlaceCodeSettingDifference> compare(
    Map<String, Object?> other,
    Map<String, Object?> own,
  ) => comparePlaceCodeSettings(
    PlaceCodeSettings.fromTitled(other),
    PlaceCodeSettings.fromTitled(own),
    strategyDefaults: globalDefaults,
  );

  group('reading', () {
    test('stored text and decoded objects read the same', () {
      final config = <String, Object?>{
        GlobalHierarchicalStrategy.strategyId: <String, Object?>{
          'segment_separator': '-',
        },
      };
      const hash = <String, Object?>{
        'length': 10,
        'entrance_hash': true,
        'salt': ' club ',
      };
      final asText = PlaceCodeSettings.fromTitled(<String, Object?>{
        ConfigKey.placeCodeStrategy: 'global_hierarchical',
        ConfigKey.placeCodeStrategyConfig: jsonEncode(config),
        ConfigKey.qcriMode: 'HASH',
        ConfigKey.qcriHashConfig: jsonEncode(hash),
      });
      final asObjects = PlaceCodeSettings.fromTitled(<String, Object?>{
        ConfigKey.placeCodeStrategy: 'global_hierarchical',
        ConfigKey.placeCodeStrategyConfig: config,
        ConfigKey.qcriMode: 'hash',
        ConfigKey.qcriHashConfig: hash,
      });

      for (final s in <PlaceCodeSettings>[asText, asObjects]) {
        expect(s.strategyId, GlobalHierarchicalStrategy.strategyId);
        expect(s.activeStrategyConfig, <String, Object?>{
          'segment_separator': '-',
        });
        expect(s.qcriHashes, isTrue);
        expect(s.qcriLength, 10);
        expect(s.entranceHash, isTrue);
        expect(s.salt, 'club');
      }
    });

    test('what is missing or unreadable stands for the generator default', () {
      final s = PlaceCodeSettings.fromTitled(<String, Object?>{
        ConfigKey.placeCodeStrategy: '  ',
        ConfigKey.placeCodeStrategyConfig: '{not json',
        ConfigKey.qcriHashConfig: <String, Object?>{'length': 99},
      });

      expect(s.strategyId, GlobalHierarchicalStrategy.strategyId);
      expect(s.activeStrategyConfig, isEmpty);
      expect(s.qcriHashes, isFalse);
      expect(s.qcriLength, PlaceCodeSettings.defaultQcriLength);
      expect(s.salt, '');
    });

    test('a document with none of the titles holds no place-code settings', () {
      // The shape the contract's own example page shows: keys this app has
      // never written, which say nothing about its settings.
      expect(
        PlaceCodeSettings.presentIn(const <String, Object?>{
          'pciStrategy': 'ro-default',
          'digits': 4,
        }),
        isFalse,
      );
      expect(PlaceCodeSettings.presentIn(const <String, Object?>{}), isFalse);
      expect(
        PlaceCodeSettings.presentIn(const <String, Object?>{
          ConfigKey.qcriMode: 'mirror',
        }),
        isTrue,
      );
    });
  });

  group('comparing', () {
    test('the same settings, one stored and one left at default, agree', () {
      expect(
        compare(<String, Object?>{
          ConfigKey.placeCodeStrategy: 'global_hierarchical',
          ConfigKey.placeCodeStrategyConfig: <String, Object?>{
            'global_hierarchical': <String, Object?>{
              'cave_place_local_index_width': 4.0,
              'segment_separator': '',
            },
          },
          ConfigKey.qcriMode: 'mirror',
        }, const <String, Object?>{}),
        isEmpty,
      );
    });

    test('a different separator is named with both values', () {
      final differences = compare(
        <String, Object?>{
          ConfigKey.placeCodeStrategyConfig: <String, Object?>{
            'global_hierarchical': <String, Object?>{'segment_separator': '-'},
          },
        },
        <String, Object?>{
          ConfigKey.placeCodeStrategyConfig: jsonEncode(<String, Object?>{
            'global_hierarchical': <String, Object?>{'segment_separator': '.'},
          }),
        },
      );

      expect(differences, <PlaceCodeSettingDifference>[
        const PlaceCodeSettingDifference(
          PlaceCodeSettingKind.strategyRule,
          ruleKey: 'segment_separator',
          theirs: '-',
          own: '.',
        ),
      ]);
    });

    test('a different strategy is named once, without its rules', () {
      final differences = compare(<String, Object?>{
        ConfigKey.placeCodeStrategy: PerCaveSequentialStrategy.strategyId,
        ConfigKey.placeCodeStrategyConfig: <String, Object?>{
          PerCaveSequentialStrategy.strategyId: <String, Object?>{
            'zero_pad_width': 3,
          },
        },
      }, const <String, Object?>{});

      expect(differences.map((d) => d.kind), <PlaceCodeSettingKind>[
        PlaceCodeSettingKind.strategy,
      ]);
      expect(differences.single.theirs, PerCaveSequentialStrategy.strategyId);
      expect(differences.single.own, GlobalHierarchicalStrategy.strategyId);
    });

    test('the hash length and salt count only where both sides hash', () {
      // Mirrored on both sides: the length and salt print nothing.
      expect(
        compare(
          <String, Object?>{
            ConfigKey.qcriHashConfig: <String, Object?>{
              'length': 12,
              'salt': 'a',
            },
          },
          <String, Object?>{
            ConfigKey.qcriHashConfig: <String, Object?>{
              'length': 8,
              'salt': 'b',
            },
          },
        ),
        isEmpty,
      );

      final differences = compare(
        <String, Object?>{
          ConfigKey.qcriMode: 'hash',
          ConfigKey.qcriHashConfig: <String, Object?>{
            'length': 12,
            'salt': 'a',
          },
        },
        <String, Object?>{
          ConfigKey.qcriMode: 'hash',
          ConfigKey.qcriHashConfig: <String, Object?>{'length': 8, 'salt': 'b'},
        },
      );
      expect(differences.map((d) => d.kind), <PlaceCodeSettingKind>[
        PlaceCodeSettingKind.qcriLength,
        PlaceCodeSettingKind.salt,
      ]);
    });

    test('a different QR mode is named, and the entrance switch only when '
        'both mirror', () {
      expect(
        compare(
          const <String, Object?>{ConfigKey.qcriMode: 'hash'},
          const <String, Object?>{ConfigKey.qcriMode: 'mirror'},
        ).map((d) => d.kind),
        <PlaceCodeSettingKind>[PlaceCodeSettingKind.qcriMode],
      );
      expect(
        compare(const <String, Object?>{
          ConfigKey.qcriHashConfig: <String, Object?>{'entrance_hash': true},
        }, const <String, Object?>{}).map((d) => d.kind),
        <PlaceCodeSettingKind>[PlaceCodeSettingKind.entranceHash],
      );
    });
  });
}
