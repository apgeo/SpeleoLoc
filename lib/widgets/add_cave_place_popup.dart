import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_place/cave_place_form_utils.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/inline_load_retry.dart';
import 'package:speleoloc/widgets/qr_scanner_launcher.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// A compact dialog for quickly adding a new cave place.
///
/// Fields: title (required), cave area (dropdown), QR code (input + scan).
/// Validates:
/// - Title must not be empty.
/// - Title must be unique among cave places for the given cave.
/// - QR code (if provided) must be unique among cave places for the given cave.
///
/// Returns the newly created [CavePlace] id via `Navigator.pop` when saved,
/// or `null` when cancelled.
class AddCavePlacePopup extends ConsumerStatefulWidget {
  const AddCavePlacePopup({super.key, required this.caveUuid});

  final Uuid caveUuid;

  @override
  ConsumerState<AddCavePlacePopup> createState() => _AddCavePlacePopupState();
}

class _AddCavePlacePopupState extends ConsumerState<AddCavePlacePopup> {
  final _titleController = TextEditingController();
  final _depthController = TextEditingController(text: '-');
  final _qrController = TextEditingController();
  Uuid? _selectedCaveAreaId;
  List<CaveArea> _caveAreas = [];
  bool _caveAreasFailed = false;
  bool _isSaving = false;
  String? _titleError;
  String? _qrError;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCaveAreas());
  }

  @override
  void dispose() {
    _titleController.dispose();
    _depthController.dispose();
    _qrController.dispose();
    super.dispose();
  }

  Future<void> _loadCaveAreas() async {
    final List<CaveArea> areas;
    try {
      areas = await ref
          .read(caveRepositoryProvider)
          .getCaveAreas(widget.caveUuid);
    } catch (e, st) {
      log.warning('reading the cave areas failed', e, st);
      if (mounted) setState(() => _caveAreasFailed = true);
      return;
    }
    if (mounted) {
      setState(() {
        _caveAreas = areas;
        _caveAreasFailed = false;
      });
    }
  }

  Future<bool> _validateTitle() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = LocServ.inst.t('title_required'));
      return false;
    }
    // Check uniqueness
    final existing = await ref
        .read(cavePlaceRepositoryProvider)
        .findCavePlaceByTitle(widget.caveUuid, title);
    if (!mounted) return false;
    if (existing != null) {
      setState(() => _titleError = LocServ.inst.t('title_already_exists'));
      return false;
    }
    setState(() => _titleError = null);
    return true;
  }

  Future<bool> _validateQr() async {
    final qrText = _qrController.text.trim();
    if (qrText.isEmpty) {
      setState(() => _qrError = null);
      return true; // PCI is optional
    }
    // Check uniqueness within cave
    final matches = await ref
        .read(cavePlaceRepositoryProvider)
        .findByPlaceCodeIdentifier(qrText, caveUuid: widget.caveUuid);
    if (!mounted) return false;
    final existing = matches.firstOrNull;
    if (existing != null) {
      setState(
        () => _qrError = LocServ.inst
            .t('qr_already_exists')
            .replaceAll('{qr}', qrText)
            .replaceAll('{title}', existing.title),
      );
      return false;
    }
    setState(() => _qrError = null);
    return true;
  }

  Future<void> _save() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    final bool titleOk;
    final bool qrOk;
    try {
      titleOk = await _validateTitle();
      qrOk = await _validateQr();
    } catch (e, st) {
      _showSaveError(e, st);
      return;
    }
    if (!mounted) return;
    if (!titleOk || !qrOk) {
      setState(() => _isSaving = false);
      return;
    }

    final title = _titleController.text.trim();
    final qrText = _qrController.text.trim();
    final qr = qrText.isEmpty ? null : qrText;
    final depth = parseDepthValue(_depthController.text);

    // Treat a bare "-" or "+" as "no depth entered" (the field starts with "-"
    // as a sign-entry convenience, so the user may not have typed a number).
    final depthRaw = _depthController.text.trim();
    final depthIsSignOnly = depthRaw == '-' || depthRaw == '+';

    if (!depthIsSignOnly && depthRaw.isNotEmpty && depth == null) {
      if (mounted)
        SnackBarService.showWarning(LocServ.inst.t('depth_invalid_number'));
      setState(() => _isSaving = false);
      return;
    }
    if (depth != null && (depth < -5000 || depth > 5000)) {
      if (mounted)
        SnackBarService.showWarning(LocServ.inst.t('depth_out_of_range'));
      setState(() => _isSaving = false);
      return;
    }

    try {
      final newUuid = Uuid.v7();
      final companion = await ref
          .read(placeCodeServiceProvider)
          .applyPciToCompanion(
            CavePlacesCompanion.insert(
              uuid: newUuid,
              title: title,
              caveUuid: widget.caveUuid,
              placeCodeIdentifier: Value(qr),
              caveAreaUuid: Value(_selectedCaveAreaId),
              depthInCave: Value(depth),
            ),
            cavePlaceUuid: newUuid,
          );
      await ref
          .read(cavePlaceRepositoryProvider)
          .addCavePlaceFromCompanion(companion);
      if (mounted) {
        Navigator.pop(context, newUuid);
      }
    } catch (e, st) {
      _showSaveError(e, st);
    }
  }

  void _showSaveError(Object error, StackTrace stack) {
    AppLogger.of('AddCavePlacePopup').warning('place not saved', error, stack);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(LocServ.inst.t('cave_place_save_failed'))),
    );
    setState(() => _isSaving = false);
  }

  Future<void> _openScanner() async {
    final code = await openQrScanner(context);
    if (code == null || !mounted) return;
    final qr = code.trim();
    if (qr.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(LocServ.inst.t('invalid_qr_code'))),
      );
      return;
    }
    _qrController.text = qr;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(LocServ.inst.t('add_cave_place_quick')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Title field
            TextField(
              controller: _titleController,
              decoration: InputDecoration(
                labelText: LocServ.inst.t('cave_place_title'),
                errorText: _titleError,
              ),
              onChanged: (_) {
                if (_titleError != null) setState(() => _titleError = null);
              },
            ),
            const SizedBox(height: 12),
            // Depth + Cave area on the same row
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                SizedBox(
                  width: 90,
                  child: TextField(
                    controller: _depthController,
                    decoration: InputDecoration(
                      labelText: "${LocServ.inst.t('depth')} '+/-'",
                    ),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    inputFormatters: [depthInputFormatter],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _caveAreasFailed
                      ? InlineLoadRetry(
                          onRetry: () => unawaited(_loadCaveAreas()),
                        )
                      : DropdownButtonFormField<Uuid?>(
                          initialValue: _selectedCaveAreaId,
                          decoration: InputDecoration(
                            labelText: LocServ.inst.t('cave_area'),
                          ),
                          items: [
                            DropdownMenuItem<Uuid?>(
                              value: null,
                              child: Text(LocServ.inst.t('none')),
                            ),
                            ..._caveAreas.map(
                              (a) => DropdownMenuItem<Uuid?>(
                                value: a.uuid,
                                child: Text(a.title),
                              ),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _selectedCaveAreaId = v),
                        ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // QR code field + scan button
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _qrController,
                    decoration: InputDecoration(
                      labelText: LocServ.inst.t('place_code_identifier'),
                      errorText: _qrError,
                    ),
                    onChanged: (_) {
                      if (_qrError != null) setState(() => _qrError = null);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _openScanner,
                  icon: const Icon(Icons.qr_code_scanner),
                  tooltip: LocServ.inst.t('scan'),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: Text(LocServ.inst.t('cancel')),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _save,
          child: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(LocServ.inst.t('save')),
        ),
      ],
    );
  }
}
