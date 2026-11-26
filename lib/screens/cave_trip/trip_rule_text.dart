import 'package:speleoloc/services/trip_rule_exception.dart';
import 'package:speleoloc/utils/localization.dart';

/// What to tell the user when a trip action was refused for breaking [rule].
String tripRuleText(TripRule rule) => LocServ.inst.t(switch (rule) {
  TripRule.startWhileOtherRecording => 'trip_start_other_running',
  TripRule.restartWhileOtherRecording => 'trip_restart_other_recording',
  TripRule.endOnLiveTrip => 'trip_window_live',
  TripRule.endBeforeStart => 'trip_window_inverted',
});
