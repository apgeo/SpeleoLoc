import 'package:speleoloc/utils/app_exceptions.dart';

/// A rule of trip recording that an action would have broken.
///
/// Screens say which in the user's language; the service has no language of
/// its own, so it names the rule and leaves the sentence to them.
enum TripRule {
  /// A new trip was asked for while another one records on this device.
  startWhileOtherRecording,

  /// An ended trip was asked to record again while another one records.
  restartWhileOtherRecording,

  /// An end time was set on a trip that has not ended.
  endOnLiveTrip,

  /// The times asked for put the end before the start.
  endBeforeStart,
}

/// Refusal of a trip action because it would break [rule].
///
/// [message] is English and meant for the log; what the user reads comes from
/// [rule].
class TripRuleException extends ValidationException {
  const TripRuleException(this.rule, super.message);

  final TripRule rule;
}
