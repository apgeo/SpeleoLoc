import 'dart:io';

import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/documentation_file_service.dart';
import 'package:speleoloc/services/documentation_repository.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/clock.dart';

/// A [DocumentationFileService] over [db] that stores under [base].
Future<DocumentationFileService> documentationFileServiceFor(
  AppDatabase db,
  Directory base, {
  Clock clock = const SystemClock(),
}) async {
  late ChangeLogger logger;
  final config = ConfigurationRepository(db);
  final currentUser = CurrentUserService(
    db,
    UserRepository(db, () => logger),
    config,
  );
  await currentUser.initialize();
  logger = ChangeLogger(db, currentUser, clock: clock);
  return DocumentationFileService(
    repository: DocumentationRepository(db, logger, currentUser),
    changeLogger: logger,
    caveTripService: CaveTripService(
      db,
      logger,
      currentUser,
      config,
      clock: clock,
    ),
    baseDir: () async => base,
    clock: clock,
  );
}
