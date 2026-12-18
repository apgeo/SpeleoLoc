import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/user_setup/user_setup_page.dart';
import 'package:speleoloc/services/user_identity/current_user_resolver.dart';
import 'package:speleoloc/utils/localization.dart';

/// The name of the automatic user cannot be taken by a person on the page
/// that asks who is using the app. Every name here is invented.
void main() {
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  testWidgets('creating a user named "System" is refused with a message, and '
      'no user is written', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(
          home: UserSetupPage(
            need: UserChoiceNeeded(UserChoiceReason.firstRun),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, ' System ');
    await tester.tap(
      find.text(LocServ.inst.t('user_setup_create_and_continue')),
    );
    await tester.pumpAndSettle();

    expect(find.text(LocServ.inst.t('username_reserved')), findsOneWidget);
    expect(await tester.runAsync(() => db.select(db.users).get()), isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
