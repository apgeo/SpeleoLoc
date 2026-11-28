import 'dart:io';

import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/raster_map_picture_files.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_file_links.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_file_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/silexgis_fetched_copy.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_picture_frame.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/image_format_sniffer.dart';

/// What fetching the map pictures did.
class SilexgisMapPicturesReport {
  const SilexgisMapPicturesReport({this.fetched = 0, this.notFetched = 0});

  final int fetched;

  /// Pictures the installation did not hand over, or that did not arrive
  /// whole. Their maps stay without a picture, and the next run asks again.
  final int notFetched;
}

/// Fetches the pictures of maps read from the rasters stream, outside the
/// page's transaction.
///
/// A map's picture is a document of the documents stream, fetched through the
/// file-address route like any photograph: the file itself where the reach
/// hands it over — the copy without location data when that is what this
/// account gets — or else the largest picture the server draws. It is stored
/// as `cave_<cave>/raster_<document>.<hash>.<extension>`, the start of its
/// hash naming the bytes — decoded pictures are cached by path for the life
/// of the process, so a picture fetched again in place would be drawn from
/// the earlier one — and the extension read from the catalogue's type, else
/// from what arrived; recorded in the copy register, so what it is a copy of
/// is known; and recorded as the local picture that stands for the
/// installation's, so it never goes back up as new bytes. It is never made a
/// documentation file: the picture belongs to its map.
///
/// A picture is fetched when the map has none yet, or when the catalogue names
/// a newer revision than the one held, or the held picture is one the server
/// drew and the map now comes with another flip or turn, and the caver has
/// not changed the map since. A picture this device sent is taken to be the revision the
/// catalogue names when it first names one.
class SilexgisRasterPictureFetcher {
  SilexgisRasterPictureFetcher({
    required AppDatabase db,
    required ChangeLogger logger,
    required SilexgisSyncApi api,
    required SilexgisFileFetcher fetcher,
    required SilexgisLocalStateRepository localState,
    required SilexgisDocumentCatalogueRepository catalogue,
    required SilexgisFileCopyRepository copies,
    required SilexgisRasterStateRepository rasters,
    required Future<Directory> Function() baseDir,
    required RasterMapPictureFiles pictures,
    required String profileUuid,
  }) : _db = db,
       _logger = logger,
       _api = api,
       _fetcher = fetcher,
       _localState = localState,
       _catalogue = catalogue,
       _copies = copies,
       _rasters = rasters,
       _baseDir = baseDir,
       _pictures = pictures,
       _profileUuid = profileUuid;

  final AppDatabase _db;
  final ChangeLogger _logger;
  final SilexgisSyncApi _api;
  final SilexgisFileFetcher _fetcher;
  final SilexgisLocalStateRepository _localState;
  final SilexgisDocumentCatalogueRepository _catalogue;
  final SilexgisFileCopyRepository _copies;
  final SilexgisRasterStateRepository _rasters;
  final Future<Directory> Function() _baseDir;
  final RasterMapPictureFiles _pictures;
  final String _profileUuid;
  final _log = AppLogger.of('SilexgisRasterPictureFetcher');

  /// The picture asked for when the catalogue does not describe the document
  /// and the file itself is withheld.
  static const int fallbackPicture = 2400;

  /// Hex digits of the picture's hash in its file name.
  static const int bytesTagLength = 16;

  Future<SilexgisMapPicturesReport> fetchPending() async {
    final revisions = await _localState.readRevisions(_profileUuid);
    var fetched = 0;
    var notFetched = 0;
    for (final state in (await _rasters.readAll(_profileUuid)).values) {
      final documentId = state.documentId;
      if (state.isPin || documentId == null) continue;
      final map = await (_db.select(
        _db.rasterMaps,
      )..where((t) => t.uuid.equalsValue(state.entityUuid))).getSingleOrNull();
      if (map == null) continue;
      final document = await _catalogue.document(_profileUuid, documentId);
      final version = document?.versionId;

      if (state.pictureSha256 != null) {
        final newer = version != null && version != state.pictureVersion;
        if (newer && state.pictureVersion == null) {
          // Bytes this device sent: the revision the catalogue names first.
          await _rasters.recordPicture(
            _profileUuid,
            map.uuid,
            sha256: state.pictureSha256!,
            version: version,
          );
          continue;
        }
        if (!newer && !await _drawnOtherwise(state, documentId)) continue;
        // A newer picture there, or one drawn another way, unless the caver
        // changed the map here since: their picture is the one to send, not
        // to replace.
        final agreed = revisions[map.uuid];
        if (agreed == null ||
            !agreed.agreesWith(map.updatedAt) ||
            map.fileHash != state.pictureSha256) {
          continue;
        }
      }

      if (await _fetch(map, documentId, document, state.pictureFrame)) {
        fetched++;
      } else {
        notFetched++;
      }
    }
    return SilexgisMapPicturesReport(fetched: fetched, notFetched: notFetched);
  }

  /// Fetches and stores one map's picture; false when it could not be had.
  Future<bool> _fetch(
    RasterMap map,
    Uuid documentId,
    SilexgisDocumentData? document,
    SilexgisPictureFrame frame,
  ) async {
    final rendition = _wanted(document);
    if (rendition == null) {
      _log.info('a map picture is not handed to this account in any form');
      return false;
    }
    final SyncFileLink? link;
    try {
      link = await _address(documentId, rendition, document == null);
    } on SilexgisException catch (e) {
      // One picture's address is not the run's: the maps are stored, and the
      // next run asks again.
      _log.info('no address for a map picture: ${e.message}');
      return false;
    }
    if (link == null) return false;

    final base = await _baseDir();
    final folder = Directory('${base.path}/cave_${map.caveUuid}');
    final version = document?.versionId;
    final partial = await _partialFor(
      folder,
      documentId,
      version,
      link.rendition,
    );
    SilexgisFetchedFile arrived;
    try {
      // What is here resumes only into the revision it was started on. With
      // none known, the bytes behind the address may have changed since, and
      // a resumed tail of another picture passes every length check.
      arrived = await _fetchFrom(
        link,
        partial,
        resumable: version != null && link.rendition.isOriginal,
      );
    } on SilexgisException catch (e) {
      // What arrived stays, for the next run to resume from.
      _log.info('a map picture did not arrive: ${e.message}');
      return false;
    } on SilexgisAddressExpired {
      return false;
    }

    final heldAs = SilexgisFetchedCopy.heldAs(document, link);
    final mismatch = SilexgisFetchedCopy.mismatch(
      document,
      link,
      heldAs,
      arrived,
    );
    if (mismatch != null) {
      _log.warning('a fetched map picture was not stored: $mismatch');
      if (await partial.exists()) await partial.delete();
      return false;
    }

    final extension = await _extension(
      link.rendition.isOriginal ? document?.mimeType : null,
      arrived.contentType,
      partial,
    );
    final relative = SilexgisRasterApplier.picturePath(
      map.caveUuid,
      documentId,
      extension,
      bytesTag: arrived.sha256.substring(0, bytesTagLength),
    );
    final collides =
        relative != map.fileName &&
        await (_db.select(_db.rasterMaps)
                  ..where(
                    (t) =>
                        t.uuid.equalsValue(map.uuid).not() &
                        t.caveUuid.equalsValue(map.caveUuid) &
                        t.mapType.equals(map.mapType) &
                        t.fileName.equals(relative),
                  )
                  ..limit(1))
                .getSingleOrNull() !=
            null;
    if (collides) {
      _log.warning('a map picture would take another map\'s file name');
      await partial.delete();
      return false;
    }
    await partial.rename('${base.path}/$relative');

    final drawnAt = link.rendition.size;
    // One transaction: a map whose hash moved without the record of what it
    // stands for would pass for the caver's own picture from then on — never
    // fetched again, and sent back up as new bytes at its next edit. The
    // map's own stamp stays: the picture is the installation's, and the map
    // agrees with it as it did before.
    await _logger.runSuspended(
      () => _db.transaction(() async {
        await (_db.update(
          _db.rasterMaps,
        )..where((t) => t.uuid.equalsValue(map.uuid))).write(
          RasterMapsCompanion(
            fileName: Value(relative),
            fileHash: Value(arrived.sha256),
            fileSize: Value(arrived.length),
          ),
        );
        await _copies.register(
          SilexgisFileCopyEntry(
            documentUuid: documentId,
            heldAs: heldAs,
            origin: SilexgisCopyOrigin.server,
            versionId: document?.versionId,
            rendition: drawnAt,
          ),
        );
        await _rasters.recordPicture(
          _profileUuid,
          map.uuid,
          sha256: arrived.sha256,
          version: document?.versionId,
          fetchedUnder: frame,
        );
      }),
    );

    // Only once the map names the new file: until then the earlier one is
    // the picture it shows. A map of another type, or a documentation file,
    // may still name it.
    if (relative != map.fileName && _isFetchedName(map, documentId)) {
      await _pictures.removeUnnamed(<String>[map.fileName]);
    }
    return true;
  }

  /// Whether the held picture is one the server drew and the map now comes
  /// with another flip or turn than the picture was drawn under. A server's
  /// drawing carries the orientation of its time, while the version of the
  /// document does not change when the picture is turned in the browser. The
  /// file itself, the copy without location and the caver's own picture are
  /// not drawn from the turn; and with either side unknown there is nothing
  /// to say that the picture is stale.
  Future<bool> _drawnOtherwise(
    SilexgisRasterState state,
    Uuid documentId,
  ) async {
    final was = (mirrored: state.fetchedMirrored, turn: state.fetchedTurn);
    final now = (
      mirrored: state.pictureFrame.mirrored,
      turn: state.pictureFrame.turn,
    );
    if (was.mirrored == null ||
        was.turn == null ||
        now.mirrored == null ||
        now.turn == null ||
        was == now) {
      return false;
    }
    final heldAs = (await _copies.read(documentId))?.heldAs;
    return heldAs == SilexgisHeldAs.rendition;
  }

  /// The file itself where the reach hands it over, else the largest picture
  /// the server draws; with no catalogue entry, the file itself is asked for.
  static SyncRendition? _wanted(SilexgisDocumentData? document) {
    if (document == null) return SyncRendition.original;
    final offered = SilexgisCatalogueEntry.offeredFor(document);
    return offered.isEmpty ? null : offered.first;
  }

  /// An address for [rendition], or for the largest picture when the file
  /// itself is withheld from a document the catalogue does not describe.
  Future<SyncFileLink?> _address(
    Uuid documentId,
    SyncRendition rendition,
    bool mayFallBack,
  ) async {
    var asked = rendition;
    for (var attempt = 0; attempt < 2; attempt++) {
      final answer = await _api.fileLinks(<SyncFileLinkRequest>[
        SyncFileLinkRequest(
          documentId: documentId.toString(),
          rendition: asked,
        ),
      ]);
      if (answer.links.isNotEmpty) return answer.links.first;
      final code = answer.refused.isEmpty ? null : answer.refused.first.code;
      if (mayFallBack &&
          asked.isOriginal &&
          code == SilexgisCodes.originalWithheld) {
        asked = SyncRendition.picture(fallbackPicture);
        continue;
      }
      _log.info('a map picture was refused: $code');
      return null;
    }
    return null;
  }

  /// Where a fetch of [documentId] at [version] in [rendition] gathers its
  /// bytes. Partials of the document's other revisions and renditions are of
  /// no further use and go.
  static Future<File> _partialFor(
    Directory folder,
    Uuid documentId,
    String? version,
    SyncRendition rendition,
  ) async {
    final stem = '.raster_$documentId.';
    final tag = '${version ?? 'unversioned'}.$rendition'.replaceAll(
      RegExp(r'[^A-Za-z0-9._-]+'),
      '_',
    );
    final partial = File('${folder.path}/$stem$tag.part');
    if (await folder.exists()) {
      await for (final entry in folder.list()) {
        final name = entry.uri.pathSegments.last;
        if (entry is File &&
            name.startsWith(stem) &&
            name.endsWith('.part') &&
            entry.path != partial.path) {
          await entry.delete();
        }
      }
    }
    return partial;
  }

  /// Fetches [link] into [partial], asking for a new address once when it
  /// expired on the way.
  Future<SilexgisFetchedFile> _fetchFrom(
    SyncFileLink link,
    File partial, {
    required bool resumable,
  }) async {
    try {
      return await _fetcher.fetch(link.url, partial, resumable: resumable);
    } on SilexgisAddressExpired {
      final again = await _api.fileLinks(<SyncFileLinkRequest>[
        SyncFileLinkRequest(
          documentId: link.documentId,
          rendition: link.rendition,
        ),
      ]);
      if (again.links.isEmpty) rethrow;
      return _fetcher.fetch(
        again.links.first.url,
        partial,
        resumable: resumable,
      );
    }
  }

  /// The extension for what arrived: the catalogue's type, the response's,
  /// the bytes themselves, or the applier's default.
  static Future<String> _extension(
    String? catalogueType,
    String? responseType,
    File file,
  ) async {
    final named =
        SilexgisDocumentFileStore.extensionFor(catalogueType) ??
        SilexgisDocumentFileStore.extensionFor(responseType);
    if (named != null) return named;
    final head = await file
        .openRead(0, 16)
        .fold<List<int>>(<int>[], (bytes, chunk) => bytes..addAll(chunk));
    return ImageFormatSniffer.extensionFor(Uint8List.fromList(head)) ??
        SilexgisRasterApplier.defaultExtension;
  }

  /// Whether the map's file name is one this fetcher gives — so the file
  /// behind it is the installation's copy, never a picture the caver picked.
  static bool _isFetchedName(RasterMap map, Uuid documentId) =>
      map.fileName.startsWith('cave_${map.caveUuid}/raster_$documentId.');
}
