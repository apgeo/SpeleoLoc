import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/utils/localization.dart';

/// Starts a scan from the page every scan lands on, so the next label is
/// one tap away instead of a trip through the menu. Larger than the bar's
/// other buttons: it is the one pressed with gloves on.
class ScanPlaceButton extends ConsumerWidget {
  const ScanPlaceButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return IconButton.filledTonal(
      key: const ValueKey('scan_place_button'),
      tooltip: LocServ.inst.t('scan_qr'),
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      icon: const Icon(Icons.qr_code_scanner, size: 28),
      onPressed: () => unawaited(
        ref.read(qrCodeLookupHandlerProvider).openAndHandle(context),
      ),
    );
  }
}
