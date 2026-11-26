import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';

/// Some devices' keystores refuse a write now and then. What escapes the store
/// has to be something the sign-in callers recognise, not the platform's own
/// error.
void main() {
  test('a write the keystore refuses once is repeated and kept', () async {
    final storage = _FlakyStorage(failures: 1);
    final store = SilexgisSecureTokenStore(storage: storage);

    await store.write('p-1', 'refresh-2');

    expect(storage.writes, 2);
    expect(await store.read('p-1'), 'refresh-2');
  });

  test('a write refused twice says the sign-in was not kept', () async {
    final storage = _FlakyStorage(failures: 2);
    final store = SilexgisSecureTokenStore(storage: storage);

    await expectLater(
      store.write('p-1', 'refresh-2'),
      throwsA(
        isA<SilexgisTokenStoreException>()
            .having((e) => e.action, 'action', SilexgisAction.reAuth)
            .having((e) => e.cause, 'cause', isA<PlatformException>()),
      ),
    );
    expect(storage.writes, 2);
  });

  test('the failure is one the sign-in callers already catch', () {
    const SilexgisException e = SilexgisTokenStoreException();
    expect(e.message, isNotEmpty);
  });
}

/// A keystore that refuses its first [failures] writes the way the Android
/// plugin does.
class _FlakyStorage extends FlutterSecureStorage {
  _FlakyStorage({required this.failures});

  final int failures;
  int writes = 0;
  final Map<String, String> _values = <String, String>{};

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writes++;
    if (writes <= failures) {
      throw PlatformException(code: 'Exception encountered');
    }
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _values[key];
}
