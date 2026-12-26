import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/web_view_crash_guard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('speleoloc/webview_crash_guard');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('installing asks Android to guard that view', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });

    await AndroidWebViewCrashGuard().install(42);

    expect(calls.single.method, 'install');
    expect(calls.single.arguments, 42);
  });

  test('a view that cannot be guarded still opens', () async {
    final guard = AndroidWebViewCrashGuard();
    // No native side at all.
    await guard.install(1);
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'error'),
    );
    await guard.install(1);
  });

  test('a lost view is announced to everyone listening', () async {
    final guard = AndroidWebViewCrashGuard();
    final first = guard.rendererGone.first;
    final second = guard.rendererGone.first;

    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('rendererGone', 42)),
      (_) {},
    );

    expect(await first, 42);
    expect(await second, 42);
  });
}
