import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/silexgis_server_text.dart';

/// The server's codes reach the caver in the caver's language; a code this
/// build does not know still says something, in the server's own words.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, String> bundle(String locale) =>
      (jsonDecode(File('assets/i18n/$locale.json').readAsStringSync())
              as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, '$v'));

  setUpAll(() async => LocServ.inst.load());
  tearDown(() => LocServ.inst.setLocale('en'));

  test('every code the client names has a sentence', () {
    final declared = RegExp(r"static const String \w+ = '([^']+)';");
    final codes = <String>{
      for (final path in const [
        'lib/services/silexgis/model/silexgis_problem.dart',
        'lib/services/silexgis/silexgis_exception.dart',
      ])
        for (final m in declared.allMatches(File(path).readAsStringSync()))
          m.group(1)!,
    };
    expect(codes, hasLength(greaterThan(60)), reason: 'the scan found codes');
    expect(codes.difference(silexgisCodeKeys.keys.toSet()), isEmpty);
  });

  for (final locale in const ['en', 'ro']) {
    test('every known code has a non-empty $locale sentence', () {
      final strings = bundle(locale);
      for (final entry in silexgisCodeKeys.entries) {
        expect(
          strings[entry.value]?.trim(),
          isNotEmpty,
          reason: '${entry.key} → ${entry.value} in $locale',
        );
      }
    });
  }

  test('Romanian sentences use the comma-below letters', () {
    final ro = bundle('ro');
    for (final key in silexgisCodeKeys.values) {
      expect(ro[key], isNot(matches(RegExp('[şţŞŢ]'))), reason: key);
    }
  });

  test('a known code is said in the active language', () async {
    await LocServ.inst.setLocale('ro');
    expect(
      silexgisRefusalText(SilexgisCodes.rowDeleted, 'The row was removed'),
      'Acest element a fost șters de pe server.',
    );
  });

  test('an unknown code falls back to what the server said', () {
    expect(
      silexgisRefusalText('sync.from_a_newer_server', 'Server words'),
      'Server words',
    );
    expect(silexgisCodeText('sync.from_a_newer_server'), isNull);
    expect(silexgisRefusalText(null, null), isNull);
  });

  group('a sync run', () {
    test(
      'that failed on a known code says it in the active language',
      () async {
        await LocServ.inst.setLocale('ro');
        const progress = SilexgisSyncProgress(
          phase: SilexgisSyncPhase.failed,
          message: 'The set is bound to a club you are no longer in',
          code: SilexgisCodes.cavingGroupForbidden,
        );
        expect(
          silexgisRunMessage(progress),
          LocServ.inst.t('silexgis_code_caving_group_forbidden'),
        );
      },
    );

    test('that failed on an unknown code keeps the server sentence', () {
      const progress = SilexgisSyncProgress(
        phase: SilexgisSyncPhase.failed,
        message: 'Server words',
        code: 'sync.from_a_newer_server',
      );
      expect(silexgisRunMessage(progress), 'Server words');
    });

    test('that did not fail shows what it reported', () {
      const progress = SilexgisSyncProgress(
        phase: SilexgisSyncPhase.completed,
        message: 'Done',
        code: SilexgisCodes.cavingGroupForbidden,
      );
      expect(silexgisRunMessage(progress), 'Done');
    });
  });

  group('a failure', () {
    setUp(() => LocServ.inst.setLocale('ro'));

    test('with a known code is translated', () {
      final e = SilexgisProblemException(
        const SilexgisProblem(
          status: 403,
          code: SilexgisCodes.cavingGroupForbidden,
          detail: 'Not a member',
        ),
      );
      expect(
        silexgisFailureText(e),
        LocServ.inst.t('silexgis_code_caving_group_forbidden'),
      );
      expect(silexgisFailureText(e), isNot('Not a member'));
    });

    test('with an unknown code shows the server detail', () {
      final e = SilexgisProblemException(
        const SilexgisProblem(
          status: 400,
          code: 'sync.from_a_newer_server',
          detail: 'Server words',
        ),
      );
      expect(silexgisFailureText(e), 'Server words');
    });

    test('without a code is read from its status', () {
      final e = SilexgisProblemException(
        const SilexgisProblem(status: 401, title: 'Unauthorized'),
      );
      expect(
        silexgisFailureText(e),
        LocServ.inst.t('silexgis_code_unauthenticated'),
      );
    });

    test('at sign-in is translated by its code', () {
      const e = SilexgisAuthException(
        'Invalid email or password',
        code: SilexgisAuthCodes.invalidCredentials,
        status: 401,
      );
      expect(
        silexgisFailureText(e),
        LocServ.inst.t('silexgis_code_invalid_credentials'),
      );
    });

    test('at sign-in with an unknown code shows the server text', () {
      const e = SilexgisAuthException(
        'The grant has been revoked',
        code: 'invalid_grant',
        status: 400,
      );
      expect(silexgisFailureText(e), 'The grant has been revoked');
    });
  });
}
