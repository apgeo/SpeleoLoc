import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/silexgis_caver_picker.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/user_details_fields.dart';

/// Adds a user, or edits [existing]. Pops `true` once saved.
///
/// The dialog owns its text fields: controllers disposed by the caller right
/// after `showDialog` returns would still be drawn by the closing animation.
class UserEditDialog extends ConsumerStatefulWidget {
  const UserEditDialog({super.key, this.existing});

  final User? existing;

  @override
  ConsumerState<UserEditDialog> createState() => _UserEditDialogState();
}

class _UserEditDialogState extends ConsumerState<UserEditDialog> {
  late final UserDetailsControllers _fields = UserDetailsControllers(
    initial: widget.existing,
  );

  /// Set while a save runs, so a second tap cannot add the user twice.
  bool _saving = false;

  @override
  void dispose() {
    _fields.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final username = _fields.usernameValue;
    if (_saving || username.isEmpty) return;
    final existing = widget.existing;
    // The automatic user keeps its own name when edited; nobody else may
    // take it.
    if (CurrentUserService.isReservedUsername(username) &&
        username != existing?.username) {
      SnackBarService.showError(LocServ.inst.t('username_reserved'));
      return;
    }
    setState(() => _saving = true);
    final repo = ref.read(userRepositoryProvider);
    final currentUser = ref.read(currentUserServiceProvider);
    try {
      final author = await currentUser.currentOrSystem();
      if (existing == null) {
        await repo.addUser(
          username: username,
          firstName: _fields.firstNameValue,
          lastName: _fields.lastNameValue,
          details: _fields.detailsValue,
          authorUserUuid: author,
        );
      } else {
        await repo.updateUser(
          existing.uuid,
          username: username,
          firstName: _fields.firstNameValue,
          lastName: _fields.lastNameValue,
          details: _fields.detailsValue,
          authorUserUuid: author,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e, st) {
      log.warning('saving the user failed', e, st);
      // The toast shows above the dialog's barrier, where a snack bar of
      // the page underneath would be hidden.
      SnackBarService.showError(LocServ.inst.t('user_save_failed'));
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    return AlertDialog(
      title: Text(
        existing == null
            ? LocServ.inst.t('add_user')
            : LocServ.inst.t('edit_user'),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            UserDetailsFields(controllers: _fields),
            if (BuildConfig.silexgisEnabled && existing != null)
              SilexgisCaverPicker(userUuid: existing.uuid),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(LocServ.inst.t('cancel')),
        ),
        TextButton(
          onPressed: _saving ? null : _save,
          child: Text(LocServ.inst.t('save')),
        ),
      ],
    );
  }
}
