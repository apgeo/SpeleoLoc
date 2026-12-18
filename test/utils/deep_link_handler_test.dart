import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/deep_link_handler.dart';

const _channel = MethodChannel('speleoloc/deep_link');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  Future<GlobalKey<NavigatorState>> pumpApp(WidgetTester tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: key, home: const SizedBox()),
    );
    return key;
  }

  testWidgets('a link that started the app is pulled and resolved', (
    tester,
  ) async {
    final resolved = <String>[];
    final handler = DeepLinkHandler.withResolver((_, code) async {
      resolved.add(code);
    })..init(await pumpApp(tester));
    messenger.setMockMethodCallHandler(_channel, (call) async {
      return call.method == 'getInitialLink' ? 'sp://CAVE-7' : null;
    });

    await handler.handleInitialLink();

    expect(resolved, ['CAVE-7']);
  });

  testWidgets('no launch link resolves nothing', (tester) async {
    final resolved = <String>[];
    final handler = DeepLinkHandler.withResolver((_, code) async {
      resolved.add(code);
    })..init(await pumpApp(tester));
    messenger.setMockMethodCallHandler(_channel, (call) async => null);

    await handler.handleInitialLink();

    expect(resolved, isEmpty);
  });

  testWidgets('a platform without the channel resolves nothing', (
    tester,
  ) async {
    final resolved = <String>[];
    final handler = DeepLinkHandler.withResolver((_, code) async {
      resolved.add(code);
    })..init(await pumpApp(tester));
    messenger.setMockMethodCallHandler(
      _channel,
      (call) async => throw MissingPluginException(),
    );

    await handler.handleInitialLink();

    expect(resolved, isEmpty);
  });

  group('links pushed while running', () {
    // Delivers [args] the way the native side does and returns the decoded
    // reply, which throws if the Dart handler failed.
    Future<Object?> push(Object? args) async {
      ByteData? reply;
      await messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall('onDeepLink', args)),
        (r) => reply = r,
      );
      return _channel.codec.decodeEnvelope(reply!);
    }

    final cases = <String, (Object?, List<String>)>{
      'valid link': ('sp://CAVE-7', ['CAVE-7']),
      'upper-case scheme': ('SP://CAVE-7', ['CAVE-7']),
      'null': (null, []),
      'int': (42, []),
      'map': (<String, Object>{'uri': 'sp://CAVE-7'}, []),
      'list': (<Object>['sp://CAVE-7'], []),
      'empty': ('', []),
      'prefix only': ('sp://', []),
      'control character': ('sp://CAVE\u00007', []),
      'huge': ('sp://${'x' * 100000}', []),
    };
    for (final MapEntry(key: name, value: (args, expected)) in cases.entries) {
      testWidgets(name, (tester) async {
        final resolved = <String>[];
        DeepLinkHandler.withResolver((_, code) async {
          resolved.add(code);
        }).init(await pumpApp(tester));

        await push(args);
        await tester.pump();

        expect(resolved, expected);
      });
    }
  });

  testWidgets('a launch link of the wrong type resolves nothing', (
    tester,
  ) async {
    final resolved = <String>[];
    final handler = DeepLinkHandler.withResolver((_, code) async {
      resolved.add(code);
    })..init(await pumpApp(tester));
    messenger.setMockMethodCallHandler(_channel, (call) async => 1547);

    await handler.handleInitialLink();

    expect(resolved, isEmpty);
  });

  testWidgets('a lookup that throws is contained', (tester) async {
    final handler = DeepLinkHandler.withResolver(
      (_, _) async => throw StateError('database closed'),
    )..init(await pumpApp(tester));

    await expectLater(handler.handleUri('sp://CAVE-7'), completes);
  });

  testWidgets('an oversized link is echoed cut short', (tester) async {
    final handler = DeepLinkHandler.withResolver((_, _) async {})
      ..init(await pumpApp(tester));
    final huge = 'sp://${'x' * 5000}';

    await handler.handleUri(huge);
    await tester.pumpAndSettle();

    final shown = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .firstWhere((s) => s.contains('xxx'));
    expect(shown.length, lessThan(200));
    expect(shown, contains('…'));
  });

  testWidgets('control characters are not echoed', (tester) async {
    final handler = DeepLinkHandler.withResolver((_, _) async {})
      ..init(await pumpApp(tester));

    await handler.handleUri('sp://A\u202EB\u0000C');
    await tester.pumpAndSettle();

    final shown = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .firstWhere((s) => s.contains('sp://A'));
    expect(shown, contains('sp://A\uFFFDB\uFFFDC'));
  });
}
