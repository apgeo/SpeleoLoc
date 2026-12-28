import 'dart:async';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speleoloc/screens/general_data/raster_map_pins_dialog.dart';
import 'package:speleoloc/services/raster_pin_rescale.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/file_digest.dart';
import 'package:speleoloc/utils/image_compression_settings.dart';
import 'package:speleoloc/utils/image_compressor.dart';
import 'package:speleoloc/utils/image_format_sniffer.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/full_screen_image_viewer.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_picture_size.dart';
import 'package:speleoloc/widgets/raster_map_image_cache.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Whether to apply image compression when picking raster map images.
const bool kCompressRasterMapImages = false;

/// What saving does with the map's points; without [scale] they stay where
/// they are stored.
class _PinsPlan {
  const _PinsPlan([this.scale]);

  final ({double x, double y})? scale;
}

class RasterMapForm extends ConsumerStatefulWidget {
  const RasterMapForm({super.key, required this.caveUuid, this.rasterMap});

  final Uuid caveUuid;
  final RasterMap? rasterMap;

  @override
  ConsumerState<RasterMapForm> createState() => _RasterMapFormState();
}

class _RasterMapFormState extends ConsumerState<RasterMapForm>
    with AppBarMenuMixin<RasterMapForm>, ProductTourMixin<RasterMapForm> {
  @override
  String get tourId => 'raster_map_form';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'title_field',
      titleLocKey: 'tour_raster_map_form_title_field_title',
      bodyLocKey: 'tour_raster_map_form_title_field_body',
    ),
    const TourStepDef(
      keyId: 'type_dropdown',
      titleLocKey: 'tour_raster_map_form_type_dropdown_title',
      bodyLocKey: 'tour_raster_map_form_type_dropdown_body',
    ),
    const TourStepDef(
      keyId: 'image_picker',
      titleLocKey: 'tour_raster_map_form_image_picker_title',
      bodyLocKey: 'tour_raster_map_form_image_picker_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_raster_map_form_menu_title',
      bodyLocKey: 'tour_raster_map_form_menu_body',
    ),
  ];

  String? _selectedMapType;
  String? _imagePath;
  String? _fullImagePath;
  final _titleController = TextEditingController();
  String?
  _pendingFileHash; // hash of the newly-picked image file (null when not changed)
  int? _pendingFileSize; // size in bytes of the newly-picked image file

  /// Path of the copy made when an image was picked and not stored yet. It
  /// is removed again when another image replaces it or the form closes
  /// without saving, so abandoned picks do not pile up in the cave folder.
  String? _unsavedPickPath;

  /// True while a pick or a save is running; both buttons are off meanwhile.
  bool _busy = false;

  /// True while a save runs. The write can still commit after the form has
  /// closed, so the unsaved pick is then the save's to remove, not
  /// [dispose]'s: removing it there could leave a stored map without its
  /// picture.
  bool _saving = false;
  static final _log = AppLogger.of('RasterMapForm');

  @override
  void initState() {
    super.initState();
    if (widget.rasterMap != null) {
      _titleController.text = widget.rasterMap!.title;
      _selectedMapType = widget.rasterMap!.mapType;
      _imagePath = widget.rasterMap!.fileName;
      unawaited(_setFullImagePath());
    } else {
      // Default select 'plane view' when adding a new raster map
      _selectedMapType = 'plane view';
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    final unsaved = _unsavedPickPath;
    if (unsaved != null && !_saving) unawaited(_deleteQuietly(unsaved));
    super.dispose();
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e, st) {
      _log.warning('could not remove an unused map image', e, st);
    }
  }

  Future<void> _setFullImagePath() async {
    if (_imagePath != null) {
      final Directory directory;
      try {
        directory = await getApplicationDocumentsDirectory();
      } catch (e, st) {
        // Without the folder the preview is missing; the map's stored
        // fields are untouched.
        _log.warning('the documents folder was not found', e, st);
        return;
      }
      _fullImagePath = '${directory.path}/$_imagePath';
      final file = File(_fullImagePath!);
      if (!await file.exists()) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            SnackBarService.showWarning(
              LocServ.inst.t('image_file_not_found_warning'),
            );
          }
        });
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> _pickImage() async {
    if (_busy) return;
    setState(() => _busy = true);
    String? copiedPath;
    try {
      copiedPath = await _pickAndStoreImage();
    } on Exception catch (e, st) {
      _log.warning('picking the map image failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('raster_map_image_failed'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    // A copy that never made it into the form is of no use to anyone.
    if (copiedPath != null && copiedPath != _unsavedPickPath) {
      unawaited(_deleteQuietly(copiedPath));
    }
  }

  /// Copies the picked image into the cave folder and puts it in the form.
  /// Returns the copy's path when it was made but not taken over (the form
  /// closed meanwhile), otherwise null.
  Future<String?> _pickAndStoreImage() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.gallery);
    if (pickedFile != null) {
      // Save to local documents directory in subfolder
      final directory = await getApplicationDocumentsDirectory();
      final subfolder = Directory('${directory.path}/cave_${widget.caveUuid}');
      if (!await subfolder.exists()) {
        await subfolder.create(recursive: true);
      }
      // The name carries the format the bytes really have; the picker may
      // hand over a PNG or WebP.
      final stamp = DateTime.now().millisecondsSinceEpoch;
      var ext = ImageFormatSniffer.extensionForPicked(
        await ImageFormatSniffer.readHead(pickedFile.path),
        pickedFile.name,
      );
      var fileName = 'raster_$stamp.$ext';
      var savedPath = '${subfolder.path}/$fileName';
      final FileDigest digest;
      // A partial copy, or one that could not be compressed, renamed or read
      // back, would stay in the cave folder with nothing pointing at it.
      var kept = false;
      try {
        await File(pickedFile.path).copy(savedPath);

        // Apply image compression if enabled by constant and settings.
        if (kCompressRasterMapImages) {
          final compressionSettings = await ImageCompressionSettings.load();
          await ImageCompressor.compressFile(
            File(savedPath),
            compressionSettings,
          );
          // Compression re-encodes as JPEG, so the name follows the result.
          final afterExt = ImageFormatSniffer.extensionFor(
            await ImageFormatSniffer.readHead(savedPath),
          );
          if (afterExt != null && afterExt != ext) {
            ext = afterExt;
            fileName = 'raster_$stamp.$ext';
            savedPath = (await File(
              savedPath,
            ).rename('${subfolder.path}/$fileName')).path;
          }
        }

        // Drop any cached decode for this path so viewers re-decode the new
        // bytes. Filenames are timestamped (so this is normally a no-op), but
        // this keeps the decoded-image cache correct if a path is ever reused.
        invalidateDecodedImage(savedPath);

        // Hash and size for duplicate detection.
        digest = await FileDigest.of(savedPath);
        kept = true;
      } finally {
        if (!kept) await _deleteQuietly(savedPath);
      }
      if (!mounted) return savedPath;

      final replaced = _unsavedPickPath;
      setState(() {
        _imagePath = 'cave_${widget.caveUuid}/$fileName';
        _fullImagePath = savedPath;
        _pendingFileHash = digest.sha256Hex;
        _pendingFileSize = digest.size;
        _unsavedPickPath = savedPath;
      });
      if (replaced != null) unawaited(_deleteQuietly(replaced));
    }
    return null;
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_imagePath == null || _selectedMapType == null) {
      SnackBarService.showWarning(
        LocServ.inst.t('please_select_image_and_map_type'),
      );
      return;
    }

    // Use filename (without extension) as title when user left title empty.
    String title = _titleController.text.trim();
    if (title.isEmpty) {
      final base = _imagePath!.split('/').last;
      final dot = base.lastIndexOf('.');
      title = dot > 0 ? base.substring(0, dot) : base;
      _titleController.text = title;
    }

    setState(() => _busy = true);
    _saving = true;
    var saved = false;
    try {
      saved = await _saveChecked(title);
    } on DuplicateEntryException {
      if (mounted) {
        SnackBarService.showWarning(
          LocServ.inst.t('raster_map_title_duplicate'),
        );
      }
    } on Exception catch (e, st) {
      _log.warning('saving the raster map failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('raster_map_save_failed'));
      }
    } finally {
      _saving = false;
      // After a successful save the form is closing; keep it locked through
      // the exit transition.
      if (!saved && mounted) setState(() => _busy = false);
      // The form closed during a save that stored nothing; the pick it would
      // have kept is of no use now.
      final unsaved = _unsavedPickPath;
      if (!mounted && unsaved != null) unawaited(_deleteQuietly(unsaved));
    }
  }

  /// Runs the duplicate checks and the write. Returns whether the form was
  /// closed after storing the map.
  Future<bool> _saveChecked(String title) async {
    // Check for a duplicate (title, map_type, cave_uuid) matching the DB UNIQUE constraint.
    final existingMaps = await ref
        .read(rasterMapRepositoryProvider)
        .findRasterMapsByTitleAndType(
          caveUuid: widget.caveUuid,
          title: title,
          mapType: _selectedMapType!,
        );
    if (!mounted) return false;
    final isDuplicate = existingMaps.any(
      (rm) => widget.rasterMap == null || rm.uuid != widget.rasterMap!.uuid,
    );
    if (isDuplicate) {
      SnackBarService.showWarning(LocServ.inst.t('raster_map_title_duplicate'));
      return false;
    }

    // Check for a duplicate image (same SHA-256 hash, same cave).
    // Only run this check when a new image was picked in this session.
    if (_pendingFileHash != null) {
      final hashMatches = await ref
          .read(rasterMapRepositoryProvider)
          .findRasterMapsByHash(
            caveUuid: widget.caveUuid,
            hash: _pendingFileHash!,
          );
      RasterMap? hashDuplicate;
      for (final rm in hashMatches) {
        if (widget.rasterMap == null || rm.uuid != widget.rasterMap!.uuid) {
          hashDuplicate = rm;
          break;
        }
      }
      if (!mounted) return false;
      if (hashDuplicate != null) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(LocServ.inst.t('raster_map_image_duplicate_title')),
            content: Text(
              LocServ.inst
                  .t('raster_map_image_duplicate_body')
                  .replaceFirst('{title}', hashDuplicate?.title ?? ''),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(LocServ.inst.t('cancel')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(LocServ.inst.t('save_anyway')),
              ),
            ],
          ),
        );
        if (proceed != true || !mounted) return false;
      }
    }

    final pins = await _planPins();
    if (pins == null || !mounted) return false;
    final definitions = ref.read(definitionRepositoryProvider);

    // Resolve the hash/size to persist: prefer the just-picked values; for
    // edits without a new image, carry over the existing stored values.
    final fileHash = _pendingFileHash ?? widget.rasterMap?.fileHash;
    final fileSize = _pendingFileSize ?? widget.rasterMap?.fileSize;

    if (widget.rasterMap != null) {
      final updated = RasterMap(
        uuid: widget.rasterMap!.uuid,
        title: title,
        mapType: _selectedMapType!,
        fileName: _imagePath!,
        fileHash: fileHash,
        fileSize: fileSize,
        caveUuid: widget.caveUuid,
        caveAreaUuid: widget.rasterMap!.caveAreaUuid,
        orderIndex: widget.rasterMap!.orderIndex,
      );
      await ref.read(rasterMapRepositoryProvider).updateRasterMap(updated);
    } else {
      final companion = RasterMapsCompanion.insert(
        uuid: Uuid.v7(),
        title: title,
        mapType: _selectedMapType!,
        fileName: _imagePath!,
        fileHash: Value(fileHash),
        fileSize: Value(fileSize),
        caveUuid: widget.caveUuid,
      );
      await ref.read(rasterMapRepositoryProvider).addRasterMap(companion);
    }
    // The picked image now belongs to the stored map, whether or not the
    // form is still open.
    _unsavedPickPath = null;
    if ((widget.rasterMap, pins.scale) case (final map?, final scale?)) {
      try {
        await definitions.scaleDefinitionsForRasterMap(
          map.uuid,
          scaleX: scale.x,
          scaleY: scale.y,
        );
      } on Exception catch (e, st) {
        // The map is stored with its new picture; its points are as they
        // were, which is what keeping them would have done.
        _log.warning('moving the points with the picture failed', e, st);
        SnackBarService.showWarning(
          LocServ.inst.t('raster_map_pins_scale_failed'),
        );
      }
    }
    if (!mounted) return false;
    Navigator.pop(context, true);
    return true;
  }

  /// What becomes of the map's points when its picture is replaced; null when
  /// the caver goes back to the form.
  ///
  /// Points are stored in the picture's pixels, here and on every device the
  /// map reaches, so a picture of another size would show them in the wrong
  /// spots. A new map, the same picture, a map without points or a picture
  /// of the very same pixel size asks nothing, and nothing moves.
  Future<_PinsPlan?> _planPins() async {
    final map = widget.rasterMap;
    final picked = _fullImagePath;
    final hash = _pendingFileHash;
    if (map == null || picked == null || hash == null || hash == map.fileHash) {
      return const _PinsPlan();
    }
    final count = await ref
        .read(definitionRepositoryProvider)
        .countDefinitionsForRasterMap(map.uuid);
    if (count == 0) return const _PinsPlan();
    if (!mounted) return null;
    final from = await _pinFrame(map);
    final to = await rasterMapPictureSize(FileImage(File(picked)));
    if (from != null && from == to) return const _PinsPlan();
    final factors = RasterPinRescale.factors(from, to);
    if (!mounted) return null;
    final choice = await showRasterMapPinsDialog(
      context,
      count: count,
      canScale: factors != null,
    );
    return switch (choice) {
      RasterMapPinsChoice.scale => _PinsPlan(factors),
      RasterMapPinsChoice.keep => const _PinsPlan(),
      null => null,
    };
  }

  /// The pixel size the map's points are stored in: the picture held here,
  /// except a server's reduced drawing of it, whose points are kept in the
  /// stored picture's pixels. That size is of use only when the server gave
  /// it and drew the picture neither turned nor flipped; otherwise the new
  /// picture cannot be matched against it.
  Future<({int width, int height})?> _pinFrame(RasterMap map) async {
    final held = await ref.read(rasterMapPictureProvider(map.uuid).future);
    if (held != null && held.heldAs == SilexgisHeldAs.rendition) {
      final frame = held.frame;
      final (width, height) = (frame.width, frame.height);
      if (width == null || height == null) return null;
      if (frame.turn != 0 || frame.mirrored != false) return null;
      return (width: width, height: height);
    }
    final directory = await getApplicationDocumentsDirectory();
    return rasterMapPictureSize(
      FileImage(File('${directory.path}/${map.fileName}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Back waits for a pick or a save to finish, so the picture it copies is
    // never left behind by a form closed halfway.
    return PopScope(canPop: !_busy, child: _buildScaffold(context));
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(
          widget.rasterMap != null
              ? LocServ.inst.t('edit_raster_map')
              : LocServ.inst.t('add_raster_map'),
        ),
        actions: [
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      // Scrollable because the form is taller than a landscape phone, and
      // than any phone once the keyboard is up.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            TextFormField(
              key: tourKeys['title_field'],
              controller: _titleController,
              decoration: InputDecoration(labelText: LocServ.inst.t('title')),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              key: tourKeys['image_picker'],
              onPressed: _busy ? null : _pickImage,
              child: Text(LocServ.inst.t('select_image')),
            ),
            if (_fullImagePath != null && File(_fullImagePath!).existsSync())
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: GestureDetector(
                  onTap: () => FullScreenImageViewer.show(
                    context,
                    File(_fullImagePath!),
                    title: _titleController.text.trim().isNotEmpty
                        ? _titleController.text.trim()
                        : null,
                  ),
                  // Decoded at the preview's height: map pictures are scans
                  // far larger than this 200 dp strip.
                  child: Image.file(
                    File(_fullImagePath!),
                    height: 200,
                    cacheHeight: (200 * MediaQuery.devicePixelRatioOf(context))
                        .ceil(),
                    fit: BoxFit.cover,
                  ),
                ),
              )
            else if (_fullImagePath != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(LocServ.inst.t('image_file_not_found_warning')),
              ),
            const SizedBox(height: 20),
            DropdownButton<String>(
              key: tourKeys['type_dropdown'],
              value: _selectedMapType,
              hint: Text(LocServ.inst.t('map_type')),
              items: [
                DropdownMenuItem(
                  value: 'plane view',
                  child: Text(LocServ.inst.t('plane_view')),
                ),
                DropdownMenuItem(
                  value: 'projected profile',
                  child: Text(LocServ.inst.t('projected_profile')),
                ),
                DropdownMenuItem(
                  value: 'extended profile',
                  child: Text(LocServ.inst.t('extended_profile')),
                ),
                DropdownMenuItem(
                  value: 'other',
                  child: Text(LocServ.inst.t('other')),
                ),
              ],
              onChanged: (value) => setState(() => _selectedMapType = value),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _busy ? null : _save,
              child: Text(LocServ.inst.t('save')),
            ),
          ],
        ),
      ),
    );
  }
}
