import 'package:intl/intl.dart';
import 'package:speleoloc/utils/localization.dart';

/// "today 08:14", "yesterday 18:02" or a dated time, in local time: how
/// recent the phone's data is matters more than the exact date.
String lastSyncWhen(DateTime at, DateTime now) {
  final local = at.toLocal();
  final time = DateFormat('HH:mm').format(local);
  final localNow = now.toLocal();
  final today = DateTime(localNow.year, localNow.month, localNow.day);
  final day = DateTime(local.year, local.month, local.day);
  // Rounded, because a day that changes clocks lasts 23 or 25 hours.
  final daysAgo = (today.difference(day).inHours / 24).round();
  if (daysAgo == 0) return LocServ.inst.t('trip_ready_today', {'time': time});
  if (daysAgo == 1) {
    return LocServ.inst.t('trip_ready_yesterday', {'time': time});
  }
  return DateFormat('yyyy/MM/dd HH:mm').format(local);
}

/// Data older than this may well be missing what others recorded since, so
/// the line asks for attention rather than reading as fine.
const Duration lastSyncStaleAfter = Duration(days: 7);
