import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_tokens.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/silexgis_server_text.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Asks for a two-factor code.
///
/// The recovery path is always offered, whatever the account lists: every
/// method can be taken away by somebody other than the person signing in, and
/// a client that offered only the listed ones could strand them.
class SilexgisTwoFactorDialog extends StatefulWidget {
  const SilexgisTwoFactorDialog({
    super.key,
    required this.challenge,
    required this.auth,
    this.codeRefused = false,
  });

  final TwoFactorChallenge challenge;
  final SilexgisAuthService auth;

  /// The code typed last was not accepted, so the box says so.
  final bool codeRefused;

  @override
  State<SilexgisTwoFactorDialog> createState() =>
      _SilexgisTwoFactorDialogState();
}

class _SilexgisTwoFactorDialogState extends State<SilexgisTwoFactorDialog> {
  final TextEditingController _code = TextEditingController();
  bool _recovery = false;
  bool _sending = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _send(String method) async {
    setState(() => _sending = true);
    try {
      await widget.auth.sendTwoFactorCode(widget.challenge, method);
      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('silexgis_code_sent'));
      }
    } on SilexgisException catch (e) {
      if (mounted) SnackBarService.showError(silexgisFailureText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // `authenticator` is read from the caver's own application and nothing is
    // sent for it; asking would be answered `auth.mfa_method_not_delivered`.
    final sendable = widget.challenge.methods
        .where((m) => m != TwoFactorChallenge.authenticator)
        .toList(growable: false);

    return AlertDialog(
      title: Text(LocServ.inst.t('silexgis_two_factor')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TextField(
            controller: _code,
            autofocus: true,
            decoration: InputDecoration(
              labelText: _recovery
                  ? LocServ.inst.t('silexgis_recovery_code')
                  : LocServ.inst.t('silexgis_code'),
              errorText: widget.codeRefused
                  ? LocServ.inst.t('silexgis_code_refused')
                  : null,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 8),
          for (final method in sendable)
            TextButton(
              onPressed: _sending ? null : () => _send(method),
              child: Text(
                LocServ.inst.t('silexgis_send_code_to', <String, String>{
                  'method': method,
                }),
              ),
            ),
          if (widget.challenge.recoveryAccepted)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _recovery,
              onChanged: (v) => setState(() => _recovery = v),
              title: Text(LocServ.inst.t('silexgis_use_recovery_code')),
            ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(LocServ.inst.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _recovery
                ? TwoFactorChallenge.asRecoveryCode(_code.text.trim())
                : _code.text.trim(),
          ),
          child: Text(LocServ.inst.t('ok')),
        ),
      ],
    );
  }
}
