import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/name_order.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/screens/settings/user_edit_dialog.dart';

/// Settings page for managing the list of known users and selecting the
/// "current user" — the identity stamped on every new/edited row's audit
/// columns and emitted on change-log entries.
class UsersPage extends ConsumerStatefulWidget {
  const UsersPage({super.key});

  @override
  ConsumerState<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends ConsumerState<UsersPage>
    with AppBarMenuMixin<UsersPage> {
  @override
  Widget build(BuildContext context) {
    final usersAsync = ref.watch(usersStreamProvider);
    final currentUser = ref.watch(currentUserServiceProvider);

    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('users')),
        actions: [buildAppBarMenuButton()],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddEditDialog(),
        tooltip: LocServ.inst.t('add_user'),
        child: const Icon(Icons.person_add),
      ),
      body: usersAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, st) {
          // Fine, not warning: a build runs this again on every rebuild.
          log.fine('users not loaded', err, st);
          return Center(child: Text(LocServ.inst.t('users_load_failed')));
        },
        data: (rows) {
          final users = _sortedForDisplay(rows);
          if (users.isEmpty) {
            return Center(child: Text(LocServ.inst.t('no_users')));
          }
          return ValueListenableBuilder<Uuid?>(
            valueListenable: currentUser.currentUserUuid,
            builder: (context, currentUuid, _) {
              return ListView.builder(
                itemCount: users.length,
                itemBuilder: (context, i) {
                  final u = users[i];
                  final isCurrent = currentUuid == u.uuid;
                  final fullName = _fullNameOf(u);
                  return ListTile(
                    leading: Icon(
                      isCurrent ? Icons.person : Icons.person_outline,
                      color: isCurrent
                          ? Theme.of(context).colorScheme.primary
                          : null,
                    ),
                    title: Text(u.username),
                    subtitle: fullName.isEmpty
                        ? (u.details == null ? null : Text(u.details!))
                        : Text(fullName),
                    trailing: isCurrent
                        ? Chip(
                            label: Text(LocServ.inst.t('current_user')),
                            backgroundColor: Theme.of(
                              context,
                            ).colorScheme.primaryContainer,
                          )
                        : TextButton(
                            onPressed: () async {
                              await currentUser.setCurrentUser(u.uuid);
                              if (mounted) setState(() {});
                            },
                            child: Text(LocServ.inst.t('select')),
                          ),
                    onTap: () => _showAddEditDialog(existing: u),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  static String _fullNameOf(User u) => [
    u.firstName,
    u.lastName,
  ].whereType<String>().where((s) => s.isNotEmpty).join(' ');

  /// By the person's name, or by the username when none is given, in the
  /// Romanian alphabet order the other lists use. The automatic user is
  /// sorted like anyone else. Ties fall back to the username, which is
  /// unique, so the order does not depend on how the rows were stored.
  static List<User> _sortedForDisplay(List<User> users) {
    String keyOf(User u) {
      final name = _fullNameOf(u);
      return name.isEmpty ? u.username : name;
    }

    return [...users]..sort((a, b) {
      final byName = compareNames(keyOf(a), keyOf(b));
      return byName != 0 ? byName : compareNames(a.username, b.username);
    });
  }

  Future<void> _showAddEditDialog({User? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => UserEditDialog(existing: existing),
    );
    if (saved == true && mounted) setState(() {});
  }
}
