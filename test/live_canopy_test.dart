// P4-T02: the app's client against a real Canopy. Skipped unless CANOPY_URL is
// set, for example with `make canopy-dev` running in ../tendrix:
//   CANOPY_URL=http://localhost:8080 flutter test test/live_canopy_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tendrix_app/api/canopy.dart';

import 'fakes.dart';

void main() {
  final url = Platform.environment['CANOPY_URL'];

  test('register, sign in, restart, sign out', () async {
    final store = MemoryStore();
    Canopy start() =>
        Canopy(base: Uri.parse(url!), store: store, client: http.Client());
    final refused = throwsA(
      isA<CanopyException>().having((e) => e.status, 'status', 401),
    );

    final email = 'app-${DateTime.now().microsecondsSinceEpoch}@example.com';
    const password = 'a long enough password';
    final canopy = start();
    await canopy.register(email, password);
    await expectLater(canopy.login(email, 'not the password'), refused);
    await canopy.login(email, password);
    expect(await canopy.sites(), isEmpty);

    final restarted = start();
    expect(await restarted.sites(), isEmpty);
    final token = store.token;
    await restarted.logout();
    expect(await restarted.hasSession(), isFalse);

    // Signing out ended the session at Canopy too, not only on this device.
    store.token = token;
    await expectLater(start().sites(), refused);
  }, skip: url == null ? 'CANOPY_URL is not set' : false);
}
