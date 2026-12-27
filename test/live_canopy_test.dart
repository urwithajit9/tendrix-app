// P4-T02: the app's client against a real Canopy. Skipped unless CANOPY_URL is
// set, for example with `make canopy-dev` running in ../tendrix:
//   CANOPY_URL=http://localhost:8080 flutter test test/live_canopy_test.dart
import 'dart:convert';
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

  test('a site, its zones, history and a command (P4-T04)', () async {
    final base = Uri.parse(url!);
    final canopy = Canopy(
      base: base,
      store: MemoryStore(),
      client: http.Client(),
      askEvery: const Duration(milliseconds: 100),
    );
    final email = 'app-${DateTime.now().microsecondsSinceEpoch}@example.com';
    const password = 'a long enough password';
    await canopy.register(email, password);
    await canopy.login(email, password);

    // The app cannot make a site or a zone yet (P4-T03, P4-T05).
    final session = await http.post(
      base.resolve('/v1/auth/login'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );
    Future<Map<String, Object?>> make(String path, Object body) async {
      final made = await http.post(
        base.resolve(path),
        headers: {
          'content-type': 'application/json',
          'authorization':
              'Bearer ${(jsonDecode(session.body) as Map)['access_token']}',
        },
        body: jsonEncode(body),
      );
      expect(made.statusCode, 201, reason: made.body);
      return (jsonDecode(made.body) as Map).cast();
    }

    final id =
        (await make('/v1/sites', {
              'name': 'Balcony',
              'lat': 35.7,
              'lon': 139.7,
              'tz': 'Asia/Tokyo',
              'topology': 'hub',
            }))['id']!
            as String;
    await make('/v1/sites/$id/zones', {
      'id': 1,
      'name': 'Basil',
      'profile_key': 'basil',
      'valve': 1,
    });

    final site = await canopy.site(id);
    expect(site.safety.at, isNull);
    expect(site.zones.single.mode, ZoneMode.watch);
    expect(site.zones.single.state.moistureStale, isTrue);
    expect((await canopy.sites()).single.zones, isEmpty);
    expect((await canopy.profiles(id)).length, greaterThan(30));
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final hourly in [true, false]) {
      expect(
        await canopy.readings(
          id,
          1,
          ReadingKind.moisture,
          from: now - 60,
          to: now,
          hourly: hourly,
        ),
        isEmpty,
      );
    }
    final audit = await canopy.events(id, from: now - 600, to: now + 5);
    expect(audit.map((e) => e.kind), contains('zone_created'));
    expect(audit.firstWhere((e) => e.kind == 'zone_created').body, isNotEmpty);

    // The hub here knows none of this, so nothing may read as done.
    expect((await canopy.hold(id)).status, CommandStatus.pending);
    expect(
      (await canopy.setAway(id, away: true)).status,
      CommandStatus.pending,
    );
    expect((await canopy.resetLockout(id)).status, CommandStatus.pending);
    expect((await canopy.site(id)).holdUntil, isNull);
    expect((await canopy.members(id)).single.role, Role.owner);
    await canopy.createZone(
      id,
      id: 2,
      name: 'Mint',
      profileKey: 'mint',
      valve: 2,
    );
    expect((await canopy.site(id)).zones, hasLength(2));

    // No hub is there to answer, and the app must not say that it watered.
    final result = await canopy.water(id, 1, const Duration(minutes: 1));
    expect(result.status, CommandStatus.pending);
  }, skip: url == null ? 'CANOPY_URL is not set' : false);
}
