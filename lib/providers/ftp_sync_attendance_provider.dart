import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';

/// Tells the FTP sync whether the app is in front of someone, so that a run
/// never waits on a question about deletions nobody can see. Read once at
/// start to keep it listening.
final ftpSyncAttendanceProvider = Provider<void>((ref) {
  void attended(bool value) =>
      ref.read(ftpSyncControllerProvider).setAttended(value);

  final listener = AppLifecycleListener(
    onHide: () => attended(false),
    onShow: () => attended(true),
  );
  ref.onDispose(listener.dispose);
});
