import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/documentation_file_helper.dart';
import 'package:speleoloc/utils/file_digest.dart';
import 'package:speleoloc/utils/image_compression_settings.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:drift/drift.dart' as drift;
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';

class EditDocumentationFilePage extends ConsumerStatefulWidget {
  const EditDocumentationFilePage({
    super.key,
    this.documentationFile,
    this.cavePlaceUuid,
    this.caveUuid,
    this.caveAreaUuid,
  });

  final DocumentationFile? documentationFile;
  final Uuid? cavePlaceUuid;
  final Uuid? caveUuid;
  final Uuid? caveAreaUuid;

  @override
  ConsumerState<EditDocumentationFilePage> createState() =>
      _EditDocumentationFilePageState();
}

class _EditDocumentationFilePageState
    extends ConsumerState<EditDocumentationFilePage>
    with
        AppBarMenuMixin<EditDocumentationFilePage>,
        ProductTourMixin<EditDocumentationFilePage> {
  @override
  String get tourId => 'edit_doc_file';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    TourStepDef(
      keyId: 'title_field',
      titleLocKey: 'tour_edit_doc_file_title_field_title',
      bodyLocKey: 'tour_edit_doc_file_title_field_body',
    ),
    TourStepDef(
      keyId: 'file_picker',
      titleLocKey: 'tour_edit_doc_file_file_picker_title',
      bodyLocKey: 'tour_edit_doc_file_file_picker_body',
    ),
    TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_edit_doc_file_menu_title',
      bodyLocKey: 'tour_edit_doc_file_menu_body',
    ),
  ];

  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  File? _pickedFile;
  String? _storedFileName;
  int? _fileSize;
  String? _fileHash;

  @override
  void initState() {
    super.initState();
    if (widget.documentationFile != null) {
      _titleCtrl.text = widget.documentationFile!.title;
      _descCtrl.text = widget.documentationFile!.description ?? '';
      _storedFileName = widget.documentationFile!.fileName;
      _fileSize = widget.documentationFile!.fileSize;
      _fileHash = widget.documentationFile!.fileHash;
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final res = await FilePicker.platform.pickFiles(allowMultiple: false);
    if (res == null || res.files.isEmpty) return;
    final path = res.files.first.path;
    if (path == null) return;
    final digest = await FileDigest.of(path);
    if (!mounted) return;
    setState(() {
      _pickedFile = File(path);
      _fileSize = digest.size;
      _fileHash = digest.sha256Hex;
    });

    // optional: compare with DB entries (only if we have size+hash)
    if (_fileSize != null && _fileHash != null) {
      final matches = await DocumentationFileHelper.findDuplicates(
        fileSize: _fileSize!,
        fileHash: _fileHash!,
      );
      if (matches.isNotEmpty) {
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Similar file(s) already present (size+hash match).',
              ),
            ),
          );
      }
    }
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.isEmpty ? null : _titleCtrl.text;
    final description = _descCtrl.text.isEmpty ? null : _descCtrl.text;

    String? fileNameToStore = _storedFileName;
    if (_pickedFile != null) {
      // Copy first, then compress the copy: the picked original is the
      // caver's own file and must keep its bytes.
      var info = await DocumentationFileHelper.saveExternalFile(_pickedFile!);
      if (DocumentationFileHelper.detectFileType(info.relativePath) ==
          'photo') {
        final cs = await ImageCompressionSettings.load();
        if (cs.enabled) {
          info = await DocumentationFileHelper.compressStoredPhoto(info, cs);
        }
      }
      fileNameToStore = info.relativePath;
      _fileSize = info.fileSize;
      _fileHash = info.fileHash;
    }

    if (widget.documentationFile != null) {
      final old = widget.documentationFile!;
      final author = await ref
          .read(currentUserServiceProvider)
          .currentOrSystem();
      final updated = old.copyWith(
        title: title,
        description: drift.Value(description),
        fileName: fileNameToStore,
        fileSize: _fileSize,
        fileHash: drift.Value(_fileHash),
        updatedAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        lastModifiedByUserUuid: drift.Value(author),
      );
      await ref
          .read(documentationRepositoryProvider)
          .replaceDocumentationFile(updated);
      await ref
          .read(changeLoggerProvider)
          .logUpdate(
            'documentation_files',
            old.uuid,
            oldValues: {
              'title': old.title,
              'description': old.description,
              'file_name': old.fileName,
              'file_size': old.fileSize,
              'file_hash': old.fileHash,
            },
            newValues: {
              'title': title,
              'description': description,
              'file_name': fileNameToStore,
              'file_size': _fileSize,
              'file_hash': _fileHash,
            },
          );
      if (mounted) Navigator.pop(context, true);
      return;
    }

    // Validation: require a file name for new records
    if (fileNameToStore == null || fileNameToStore.isEmpty) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LocServ.inst.t('please_select_file'))),
        );
      return;
    }

    final parentLink = await ref
        .read(documentationRepositoryProvider)
        .getDocumentationParentLink(
          cavePlaceUuid: widget.cavePlaceUuid,
          caveUuid: widget.caveUuid,
          caveAreaUuid: widget.caveAreaUuid,
        );

    // Insert new (use insert ctor which expects plain values for required fields)
    final companion = DocumentationFilesCompanion.insert(
      uuid: Uuid.v7(),
      title: title ?? '',
      fileName: fileNameToStore,
      fileSize: _fileSize ?? 0,
      fileType: DocumentationFileHelper.detectFileType(fileNameToStore),
    );

    // optional fields set via copyWith on companion
    final withOptional = companion.copyWith(
      description: drift.Value(description),
      fileSize: drift.Value(_fileSize ?? 0),
      fileHash: drift.Value(_fileHash),
      createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
    );

    try {
      final newUuid = await ref
          .read(documentationRepositoryProvider)
          .insertDocumentationFile(
            companion: withOptional,
            parentLink: parentLink,
          );
      await ref
          .read(changeLoggerProvider)
          .logInsert('documentation_files', newUuid);
      if (mounted) Navigator.pop(context, true);
    } catch (e, st) {
      log.warning('saving the document failed', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(LocServ.inst.t('document_save_failed'))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.documentationFile != null;
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(
          editing
              ? LocServ.inst.t('edit')
              : '${LocServ.inst.t('add')} ${LocServ.inst.t('documentation_files')}',
        ),
        actions: [
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            TextFormField(
              key: tourKeys['title_field'],
              controller: _titleCtrl,
              decoration: InputDecoration(labelText: LocServ.inst.t('title')),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _descCtrl,
              decoration: InputDecoration(
                labelText: LocServ.inst.t('description'),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                ElevatedButton.icon(
                  key: tourKeys['file_picker'],
                  onPressed: _pick,
                  icon: const Icon(Icons.attach_file),
                  label: Text(LocServ.inst.t('select_file')),
                ),
                const SizedBox(width: 12),
                if (_pickedFile != null)
                  Flexible(
                    child: Text(
                      _pickedFile!.path.split(Platform.pathSeparator).last,
                    ),
                  ),
                if (_pickedFile == null && _storedFileName != null)
                  Flexible(child: Text(_storedFileName!)),
              ],
            ),
            const SizedBox(height: 12),
            // A Wrap, not a Row: the hash is 64 characters with no break in
            // them, wider than any phone, and goes to a line of its own.
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text('${LocServ.inst.t('file_size')}: ${_fileSize ?? '-'}'),
                Text('hash: ${_fileHash ?? '-'}'),
              ],
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _save,
              child: Text(LocServ.inst.t('save')),
            ),
          ],
        ),
      ),
    );
  }
}
