import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';

/// The string key of every SilexGIS code this build can say in the caver's
/// language.
///
/// The server writes its `detail` and `title` in English and for a human
/// reading a log; its `code` is the stable part. A code missing here is shown
/// as the server's own sentence, so a code a newer server adds still reaches
/// the caver, in English, until it is added here.
const Map<String, String> silexgisCodeKeys = <String, String>{
  // Reading.
  SilexgisCodes.setNotFound: 'silexgis_code_set_not_found',
  SilexgisCodes.cursorInvalid: 'silexgis_code_cursor_invalid',
  SilexgisCodes.cursorStale: 'silexgis_code_cursor_stale',

  // Editing a sync set.
  SilexgisCodes.rootNotFound: 'silexgis_code_root_not_found',
  SilexgisCodes.cavingGroupNotFound: 'silexgis_code_caving_group_not_found',
  SilexgisCodes.cavingGroupForbidden: 'silexgis_code_caving_group_forbidden',
  SilexgisCodes.setRevisionRequired: 'silexgis_code_set_revision_required',
  SilexgisCodes.setConflict: 'silexgis_code_set_conflict',
  SilexgisCodes.validationFailed: 'silexgis_code_validation_failed',

  // A whole batch.
  SilexgisCodes.contractUnsupported: 'silexgis_code_contract_unsupported',
  SilexgisCodes.batchTooLarge: 'silexgis_code_batch_too_large',
  SilexgisCodes.batchConflict: 'silexgis_code_batch_conflict',
  SilexgisCodes.clientUpdateRequired: 'silexgis_code_client_update_required',
  SilexgisCodes.featureDisabled: 'silexgis_code_feature_disabled',

  // One row.
  SilexgisCodes.conflict: 'silexgis_code_conflict',
  SilexgisCodes.rowNotFound: 'silexgis_code_row_not_found',
  SilexgisCodes.idConflict: 'silexgis_code_id_conflict',
  SilexgisCodes.rowDeleted: 'silexgis_code_row_deleted',
  SilexgisCodes.rowForbidden: 'silexgis_code_row_forbidden',
  SilexgisCodes.rowDeleteForbidden: 'silexgis_code_row_delete_forbidden',
  SilexgisCodes.createForbidden: 'silexgis_code_create_forbidden',
  SilexgisCodes.setUnbound: 'silexgis_code_set_unbound',
  SilexgisCodes.parentRequired: 'silexgis_code_parent_required',
  SilexgisCodes.parentNotFound: 'silexgis_code_parent_not_found',
  SilexgisCodes.parentForbidden: 'silexgis_code_parent_forbidden',
  SilexgisCodes.locationForbidden: 'silexgis_code_location_forbidden',
  SilexgisCodes.geometryInvalid: 'silexgis_code_geometry_invalid',
  SilexgisCodes.typeUnknown: 'silexgis_code_type_unknown',
  SilexgisCodes.kindUnsupported: 'silexgis_code_kind_unsupported',

  // The people directory.
  SilexgisCodes.accessForbidden: 'silexgis_code_access_forbidden',
  SilexgisCodes.personNotListed: 'silexgis_code_person_not_listed',

  // Files and documents.
  SilexgisCodes.documentUnavailable: 'silexgis_code_document_unavailable',
  SilexgisCodes.originalWithheld: 'silexgis_code_original_withheld',
  SilexgisCodes.renditionUnavailable: 'silexgis_code_rendition_unavailable',
  SilexgisCodes.fileBytesMissing: 'silexgis_code_file_bytes_missing',
  SilexgisCodes.fileHashMismatch: 'silexgis_code_file_hash_mismatch',
  SilexgisCodes.targetNotFound: 'silexgis_code_target_not_found',

  // Trips.
  SilexgisCodes.caveNotFound: 'silexgis_code_cave_not_found',
  SilexgisCodes.recordingNotFound: 'silexgis_code_recording_not_found',
  SilexgisCodes.placeNotFound: 'silexgis_code_place_not_found',

  // Raster maps, pins and places at stations.
  SilexgisCodes.areaNotFound: 'silexgis_code_area_not_found',
  SilexgisCodes.mapCaveFixed: 'silexgis_code_map_cave_fixed',
  SilexgisCodes.rasterNotAnImage: 'silexgis_code_raster_not_an_image',
  SilexgisCodes.rasterMapNotFound: 'silexgis_code_raster_map_not_found',
  SilexgisCodes.pinExists: 'silexgis_code_pin_exists',
  SilexgisCodes.surveyNotFound: 'silexgis_code_survey_not_found',
  SilexgisCodes.placeStationExists: 'silexgis_code_place_station_exists',

  // Sending file bytes.
  SilexgisCodes.fileTooLarge: 'silexgis_code_file_too_large',
  SilexgisCodes.fileTypeNotAccepted: 'silexgis_code_file_type_not_accepted',
  SilexgisCodes.quotaExceeded: 'silexgis_code_quota_exceeded',
  SilexgisCodes.chunkOutOfOrder: 'silexgis_code_chunk_out_of_order',
  SilexgisCodes.sizeMismatch: 'silexgis_code_size_mismatch',
  SilexgisCodes.uploadIncomplete: 'silexgis_code_upload_incomplete',
  SilexgisCodes.sessionNotFound: 'silexgis_code_session_not_found',
  'upload.length_required': 'silexgis_code_length_required',

  // The QR landing route.
  SilexgisCodes.qrNotFound: 'silexgis_code_qr_not_found',

  // Answered before any route runs; an older server sends them without a
  // code, which [silexgisFailureText] reads from the status instead.
  'auth.unauthenticated': 'silexgis_code_unauthenticated',
  'rate.limited': 'silexgis_code_rate_limited',

  // Signing in.
  SilexgisAuthCodes.invalidCredentials: 'silexgis_code_invalid_credentials',
  SilexgisAuthCodes.mfaRequired: 'silexgis_code_mfa_required',
  SilexgisAuthCodes.mfaInvalid: 'silexgis_code_mfa_invalid',
  SilexgisAuthCodes.lockedOut: 'silexgis_code_locked_out',
  SilexgisAuthCodes.emailNotConfirmed: 'silexgis_code_email_not_confirmed',
  SilexgisAuthCodes.mfaMethodNotDelivered:
      'silexgis_code_mfa_method_not_delivered',
  SilexgisAuthCodes.mfaMethodUnavailable:
      'silexgis_code_mfa_method_unavailable',
  SilexgisAuthCodes.mfaResendTooSoon: 'silexgis_code_mfa_resend_too_soon',
  SilexgisAuthCodes.mfaSendFailed: 'silexgis_code_mfa_send_failed',

  // Passed through a refused row from the server's shared write service.
  'feature.parent_required': 'silexgis_code_feature_parent_required',
  'feature.parent_duplicate': 'silexgis_code_feature_parent_duplicate',
  'feature.primary_parent': 'silexgis_code_feature_primary_parent',
  'feature.hierarchy_cycle': 'silexgis_code_feature_hierarchy_cycle',
  'feature.not_found': 'silexgis_code_feature_not_found',
  'feature.type_required': 'silexgis_code_feature_type_required',
  'feature.geometry_invalid': 'silexgis_code_geometry_invalid',
  'feature.properties_invalid': 'silexgis_code_feature_properties_invalid',
  'cave.not_found': 'silexgis_code_cave_not_found',
  'entrance.not_of_cave': 'silexgis_code_entrance_not_of_cave',
};

/// The caver's-language sentence for [code], or null for a code this build
/// cannot say.
String? silexgisCodeText(String? code) {
  final key = silexgisCodeKeys[code];
  return key == null ? null : LocServ.inst.t(key);
}

/// What to show for a server's refusal of one item: the sentence for [code],
/// else the server's own [serverText], else null when the server said
/// neither.
String? silexgisRefusalText(String? code, String? serverText) =>
    silexgisCodeText(code) ?? serverText;

/// What to show for a failure on the SilexGIS channel.
///
/// The exception, with the server's own sentence, goes to the log here, since
/// what the caver reads replaces it.
String silexgisFailureText(SilexgisException e) {
  final text = switch (e) {
    SilexgisProblemException() => silexgisCodeText(
      e.code ?? _codeOfStatus(e.status),
    ),
    SilexgisAuthException() => silexgisCodeText(
      e.code ?? _codeOfStatus(e.status),
    ),
    _ => null,
  };
  if (text == null) return e.message;
  _log.info('shown translated: ${e.runtimeType} ${_codeOf(e)}: ${e.message}');
  return text;
}

/// The line a sync run shows: for a failure the server named a known code
/// for, the sentence for that code; otherwise what the run reported.
///
/// The run's own report of the failure is logged where it is made.
String silexgisRunMessage(SilexgisSyncProgress progress) {
  if (progress.phase != SilexgisSyncPhase.failed) return progress.message;
  return silexgisCodeText(progress.code) ?? progress.message;
}

String? _codeOfStatus(int? status) => switch (status) {
  401 => 'auth.unauthenticated',
  429 => 'rate.limited',
  _ => null,
};

String? _codeOf(SilexgisException e) => switch (e) {
  SilexgisProblemException() => e.code,
  SilexgisAuthException() => e.code,
  _ => null,
};

final _log = AppLogger.of('SilexgisServerText');
