import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/deep_link_parser.dart';
import 'package:speleoloc/utils/qr_label_payload.dart';

void main() {
  group('accepted links', () {
    final cases = <String, (Object?, String)>{
      'numeric code': ('sp://1547', '1547'),
      'hierarchical code': ('sp://RO-CLB-001-002-005', 'RO-CLB-001-002-005'),
      'hashed qcri': ('sp://a1b2c3d4', 'a1b2c3d4'),
      'bare code (manual input)': ('CAVE-7', 'CAVE-7'),
      'surrounding spaces and newline': ('  sp://CAVE-7 \n', 'CAVE-7'),
      'spaces after the prefix': ('sp://  CAVE-7', 'CAVE-7'),
      'upper-case scheme': ('SP://CAVE-7', 'CAVE-7'),
      'mixed-case scheme': ('Sp://CAVE-7', 'CAVE-7'),
      'code keeps its own case': ('sp://AbC', 'AbC'),
      // Kept as written: labels are printed verbatim, and a typed code may
      // itself contain '%'.
      'percent-encoding is not decoded': ('sp://A%20B', 'A%20B'),
      'malformed percent sequence': ('sp://%E0%A4%A', '%E0%A4%A'),
      'non-ASCII code': ('sp://Peștera-ț', 'Peștera-ț'),
      'trailing slash stays': ('sp://1547/', '1547/'),
      'query stays': ('sp://1547?x=1', '1547?x=1'),
      'fragment stays': ('sp://1547#frag', '1547#frag'),
      'extra path segments stay': ('sp://host/path/1547', 'host/path/1547'),
      'prefix only once': ('sp://sp://X', 'sp://X'),
      'no-slash form is a bare code': ('sp:1547', 'sp:1547'),
      'web label is not unwrapped': (
        'https://speo.example.org/q/k3f9x2',
        'https://speo.example.org/q/k3f9x2',
      ),
      'exactly the length cap': (
        'sp://${'a' * (DeepLinkParser.maxLength - 5)}',
        'a' * (DeepLinkParser.maxLength - 5),
      ),
    };
    for (final MapEntry(key: name, value: (input, code)) in cases.entries) {
      test(name, () {
        final r = DeepLinkParser.parse(input);
        expect(r.isAccepted, isTrue, reason: '${r.rejection}');
        expect(r.code, code);
      });
    }
  });

  group('refused links', () {
    final cases = <String, (Object?, DeepLinkRejection)>{
      'null': (null, DeepLinkRejection.notText),
      'int': (42, DeepLinkRejection.notText),
      'map': (<String, Object>{'uri': 'sp://X'}, DeepLinkRejection.notText),
      'list': (<Object>['sp://X'], DeepLinkRejection.notText),
      'bool': (true, DeepLinkRejection.notText),
      'empty': ('', DeepLinkRejection.empty),
      'spaces only': ('   ', DeepLinkRejection.empty),
      'prefix only': ('sp://', DeepLinkRejection.empty),
      'upper-case prefix only': ('SP://', DeepLinkRejection.empty),
      'prefix and spaces': ('sp://   ', DeepLinkRejection.empty),
      'one past the cap': (
        'a' * (DeepLinkParser.maxLength + 1),
        DeepLinkRejection.tooLong,
      ),
      'huge': ('sp://${'x' * 1000000}', DeepLinkRejection.tooLong),
      'NUL': ('sp://A\u0000B', DeepLinkRejection.controlCharacter),
      'inner newline': ('sp://A\nB', DeepLinkRejection.controlCharacter),
      'inner tab': ('sp://A\tB', DeepLinkRejection.controlCharacter),
      'escape': ('sp://\u001b[31mX', DeepLinkRejection.controlCharacter),
      'DEL': ('sp://A\u007fB', DeepLinkRejection.controlCharacter),
      'C1 control': ('sp://A\u0085B', DeepLinkRejection.controlCharacter),
    };
    for (final MapEntry(key: name, value: (input, reason)) in cases.entries) {
      test(name, () {
        final r = DeepLinkParser.parse(input);
        expect(r.isAccepted, isFalse);
        expect(r.code, isNull);
        expect(r.rejection, reason);
      });
    }
  });

  test('every label the app composes parses back to its code', () {
    for (final code in ['1547', 'RO-CLB-001-002-005', 'a1b2c3d4', 'X.Y_Z']) {
      expect(DeepLinkParser.parse(QrLabelPayload.compose(code)).code, code);
      expect(
        DeepLinkParser.parse(
          QrLabelPayload.compose(code, includeDeepLinkPrefix: false),
        ).code,
        code,
      );
    }
  });
}
