import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/text_prompt_dialog.dart';
import 'package:speleoloc/utils/app_colors.dart';

/// Screen for managing trip report document templates.
///
/// Users can:
///   - View the list of stored templates
///   - Add new templates (ODF/DOCX) from the device
///   - Delete templates with confirmation
class TripReportTemplatesPage extends ConsumerStatefulWidget {
  const TripReportTemplatesPage({super.key});

  @override
  ConsumerState<TripReportTemplatesPage> createState() =>
      _TripReportTemplatesPageState();
}

class _TripReportTemplatesPageState
    extends ConsumerState<TripReportTemplatesPage> {
  List<TripReportTemplate> _templates = [];
  bool _loading = true;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<TripReportTemplate> templates;
    try {
      templates = await ref
          .read(tripReportTemplateRepositoryProvider)
          .getTripReportTemplates();
    } catch (e, st) {
      log.warning('loading the report templates failed', e, st);
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _templates = templates;
        _loadFailed = false;
        _loading = false;
      });
    }
  }

  void _retry() {
    setState(() {
      _loadFailed = false;
      _loading = true;
    });
    unawaited(_load());
  }

  Future<void> _addTemplate() async {
    final service = ref.read(tripReportExportServiceProvider);
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['odt', 'docx'],
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return;

    final pickedFile = File(result.files.single.path!);
    final format = service.detectFormat(pickedFile.path);
    if (format == null) {
      if (mounted) {
        SnackBarService.showWarning(
          LocServ.inst.t('template_unsupported_format'),
        );
      }
      return;
    }

    // Ask for a title
    if (!mounted) return;
    final title = await showTextPromptDialog(
      context,
      title: LocServ.inst.t('template_add_title'),
      label: LocServ.inst.t('template_name'),
      confirmLabel: LocServ.inst.t('ok'),
      initialText: pickedFile.uri.pathSegments.last.replaceAll(
        RegExp(r'\.(odt|docx)$'),
        '',
      ),
    );
    if (title == null || !mounted) return;
    if (title.isEmpty) {
      SnackBarService.showWarning(LocServ.inst.t('title_required'));
      return;
    }

    try {
      final storedFileName = await service.storeTemplateFile(pickedFile);
      await ref
          .read(tripReportTemplateRepositoryProvider)
          .insertTripReportTemplate(
            title: title,
            fileName: storedFileName,
            fileSize: pickedFile.lengthSync(),
            format: format,
          );
      await _load();
      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('template_added'));
      }
    } catch (e, st) {
      log.warning('adding a report template failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('template_add_failed'));
      }
    }
  }

  Future<void> _deleteTemplate(TripReportTemplate template) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(
          LocServ.inst.t('template_delete_confirm', {'name': template.title}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(LocServ.inst.t('yes')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final reports = ref.read(tripReportExportServiceProvider);
    try {
      // The row goes first: a file that outlives it is a stray, while a row
      // whose file is gone would fail every export that picks it.
      await ref
          .read(tripReportTemplateRepositoryProvider)
          .deleteTripReportTemplate(template.uuid);
      await reports.deleteTemplateFile(template.fileName);
      await _load();
      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('template_deleted'));
      }
    } catch (e, st) {
      log.warning('deleting a report template failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('template_delete_failed'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(LocServ.inst.t('template_manage_title'))),
      floatingActionButton: FloatingActionButton(
        onPressed: _addTemplate,
        tooltip: LocServ.inst.t('template_add_title'),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? LoadErrorView(onRetry: _retry)
          : _templates.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  LocServ.inst.t('template_none'),
                  style: TextStyle(color: AppColors.of(context).mutedText),
                ),
              ),
            )
          : ListView.builder(
              itemCount: _templates.length,
              itemBuilder: (context, index) {
                final t = _templates[index];
                return ListTile(
                  leading: Icon(
                    t.format == 'odt' ? Icons.description : Icons.article,
                    color: AppColors.of(
                      context,
                    ).legible(t.format == 'odt' ? Colors.blue : Colors.indigo),
                  ),
                  title: Text(t.title),
                  subtitle: Text(
                    '${t.format.toUpperCase()} · ${_formatFileSize(t.fileSize)}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete, color: Colors.red),
                    onPressed: () => _deleteTemplate(t),
                  ),
                );
              },
            ),
    );
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
