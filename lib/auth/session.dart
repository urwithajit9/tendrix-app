import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../api/canopy.dart';
import '../hub/hub.dart';

class SecureTokenStore implements TokenStore {
  const SecureTokenStore();

  static const _key = 'refresh_token';
  static const _storage = FlutterSecureStorage(
    // Readable after the first unlock, and never copied to another device.
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String? token) => token == null
      ? _storage.delete(key: _key)
      : _storage.write(key: _key, value: token);
}

class SecureHubStore implements HubStore {
  const SecureHubStore();
  static const _key = 'hubs';

  @override
  Future<List<HubLink>> read() async =>
      decodeHubs(await SecureTokenStore._storage.read(key: _key));

  @override
  Future<void> write(List<HubLink> hubs) =>
      SecureTokenStore._storage.write(key: _key, value: encodeHubs(hubs));
}

final canopyProvider = Provider<Canopy>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return Canopy(
    // 10.0.2.2 is the development machine, seen from the Android emulator.
    base: canopyBase(
      const String.fromEnvironment(
        'CANOPY_URL',
        defaultValue: 'http://10.0.2.2:8080',
      ),
      release: kReleaseMode,
    ),
    store: const SecureTokenStore(),
    hubStore: const SecureHubStore(),
    client: client,
  );
});

/// Whether somebody is signed in on this device.
final sessionProvider = AsyncNotifierProvider<SessionNotifier, bool>(
  SessionNotifier.new,
);

class SessionNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() {
    final canopy = ref.watch(canopyProvider);
    canopy.onSignedOut = () => state = const AsyncData(false);
    return canopy.hasSession();
  }

  Future<void> signIn(String email, String password) async {
    await ref.read(canopyProvider).login(email, password);
    state = const AsyncData(true);
  }

  Future<void> signOut() async {
    // The screen changes at once; telling Canopy can take until the timeout.
    final done = ref.read(canopyProvider).logout();
    state = const AsyncData(false);
    await done;
  }
}
