import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/field_status_providers.dart';
import 'package:speleoloc/widgets/tour_auto_start_scope.dart';

/// Keeps [TourAutoStartScope] current with the trip and detection state, so
/// no help tour starts by itself on a screen first opened underground.
class FieldTourGate extends ConsumerWidget {
  const FieldTourGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => TourAutoStartScope(
    inTheField: ref.watch(inTheFieldProvider),
    child: child,
  );
}
