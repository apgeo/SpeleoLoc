import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/name_order.dart';

/// The `trip_report_templates` rows; the template files on disk belong to
/// `TripReportExportService`.
class TripReportTemplateRepository implements ITripReportTemplateRepository {
  TripReportTemplateRepository(this._database, this._logger);

  final AppDatabase _database;
  final ChangeLogger _logger;
  final _log = AppLogger.of('TripReportTemplateRepository');

  @override
  Future<List<TripReportTemplate>> getTripReportTemplates() async {
    try {
      final rows = await _database.select(_database.tripReportTemplates).get();
      // Sorted here rather than in SQL: binary collation puts ș and ț after z.
      return rows..sort((a, b) => compareNames(a.title, b.title));
    } catch (e, st) {
      _log.severe('Failed to load trip report templates', e, st);
      throw DbException(
        'Failed to load trip report templates',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<Uuid> insertTripReportTemplate({
    required String title,
    required String fileName,
    required int fileSize,
    required String format,
  }) async {
    try {
      final uuid = Uuid.v7();
      await _database
          .into(_database.tripReportTemplates)
          .insert(
            TripReportTemplatesCompanion.insert(
              uuid: uuid,
              title: title,
              fileName: fileName,
              fileSize: fileSize,
              format: format,
              createdAt: Value(DateTime.now().millisecondsSinceEpoch),
            ),
          );
      await _logger.logInsert('trip_report_templates', uuid);
      return uuid;
    } catch (e, st) {
      _log.severe('Failed to insert trip report template', e, st);
      throw DbException(
        'Failed to insert trip report template',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> deleteTripReportTemplate(Uuid uuid) async {
    try {
      await _database.transaction(() async {
        final template = await (_database.select(
          _database.tripReportTemplates,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        await (_database.delete(
          _database.tripReportTemplates,
        )..where((t) => t.uuid.equalsValue(uuid))).go();
        if (template != null) {
          await _logger.logDelete(
            'trip_report_templates',
            uuid,
            oldValues: {
              'title': template.title,
              'file_name': template.fileName,
            },
          );
        }
      });
    } catch (e, st) {
      _log.severe('Failed to delete trip report template', e, st);
      throw DbException(
        'Failed to delete trip report template',
        cause: e,
        stackTrace: st,
      );
    }
  }
}
