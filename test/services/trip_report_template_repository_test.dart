import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/trip_report_template_repository.dart';
import 'package:speleoloc/services/user_repository.dart';

void main() {
  late AppDatabase db;
  late TripReportTemplateRepository templates;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    late ChangeLogger loggerRef;
    final currentUser = CurrentUserService(
      db,
      UserRepository(db, () => loggerRef),
      ConfigurationRepository(db),
    );
    await currentUser.initialize();
    loggerRef = ChangeLogger(db, currentUser);
    templates = TripReportTemplateRepository(db, loggerRef);
  });
  tearDown(() => db.close());

  test('templates list in Romanian alphabet order', () async {
    for (final title in <String>['Țara', 'Zona', 'Şarpe', 'Sala', 'tabel']) {
      await templates.insertTripReportTemplate(
        title: title,
        fileName: 'invented.docx',
        fileSize: 1,
        format: 'docx',
      );
    }

    final titles = (await templates.getTripReportTemplates()).map(
      (t) => t.title,
    );
    expect(titles, <String>['Sala', 'Şarpe', 'tabel', 'Țara', 'Zona']);
  });
}
