// APP-020: the hub first when it is there, Canopy otherwise.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tendrix_app/api/canopy.dart';
import 'package:tendrix_app/hub/hub.dart';

import 'fakes.dart';

void main() {
  late FakeCanopy fake;
  late FakeHub hub;
  late MemoryHubs hubs;
  late Canopy canopy;

  setUp(() {
    fake = FakeCanopy(sites: [siteJson()])
      ..refresh = 't'
      ..results = [
        {'status': 'done'},
      ];
    hub = FakeHub();
    hubs = MemoryHubs([hubLink]);
    canopy = fake.client(MemoryStore('t'), hubs: hubs, hub: hub);
  });

  test('at home without the internet, the hub does everything', () async {
    fake.offline = true;
    expect((await canopy.sites()).single.name, 'Balcony');
    // Under Canopy's id, or the next request would ask for the wrong site.
    expect((await canopy.site('s1')).id, 's1');
    final watered = await canopy.water('s1', 1, const Duration(minutes: 1));
    expect(watered.status, CommandStatus.done);
    expect((await canopy.hold('s1')).status, CommandStatus.done);
    final points = await canopy.readings(
      's1',
      1,
      ReadingKind.moisture,
      from: 0,
      to: 9,
      hourly: false,
    );
    expect(points.single.value, 42);
    expect(
      hub.calls,
      containsAll([
        'POST https://hub.test:8443/local/v1/sites/home/zones/1/water',
        'POST https://hub.test:8443/local/v1/sites/home/hold',
      ]),
    );
  });

  test('away from home, Canopy does it and the hub is left alone', () async {
    hub.away = true;
    for (var i = 0; i < 3; i++) {
      expect((await canopy.site('s1')).name, 'Balcony');
    }
    expect(hub.calls, hasLength(1), reason: 'every try delays the screen');
    final watered = await canopy.water('s1', 1, const Duration(minutes: 1));
    expect(watered.status, CommandStatus.done);
    expect(fake.calls, contains('POST /v1/sites/s1/zones/1/water'));
  });

  test('a command the hub may have had is never sent again', () async {
    hub.dropsCommands = true;
    final watered = await canopy.water('s1', 1, const Duration(minutes: 1));
    expect(watered.status, CommandStatus.pending);
    expect(fake.calls.where((c) => c.contains('water')), isEmpty);
  });

  test('a token revoked at the hub leaves Canopy working', () async {
    hubs.hubs = [
      HubLink.fromJson({...hubLink.toJson(), 'token': 'old'}),
    ];
    expect((await canopy.site('s1')).name, 'Balcony');
    final watered = await canopy.water('s1', 1, const Duration(minutes: 1));
    expect(watered.status, CommandStatus.done);
    expect(hub.calls.where((c) => c.startsWith('POST')), isEmpty);
  });

  test('signing out forgets the hub, which works without an account', () async {
    await canopy.logout();
    expect(hubs.hubs, isEmpty);
  });

  test('what is stored comes back', () {
    final back = decodeHubs(encodeHubs([hubLink])).single;
    expect(back.toJson(), hubLink.toJson());
    expect(decodeHubs(null), isEmpty);
  });

  group('over TLS', () {
    late HttpServer server;
    late String address;

    // Made as hub-api makes its own (see test/hub_cert/README.md).
    SecurityContext identity() => SecurityContext()
      ..useCertificateChain('test/hub_cert/cert.pem')
      ..usePrivateKey('test/hub_cert/key.pem');

    setUp(() async {
      server = await HttpServer.bindSecure('127.0.0.1', 0, identity());
      address = '127.0.0.1:${server.port}';
      server.listen((r) {
        r.response
          ..write(jsonEncode([]))
          ..close();
      });
    });
    tearDown(() => server.close(force: true));

    test('the hub is known by its certificate and nothing else', () async {
      final seen = (await lookAtHub(address))!;
      expect(seen.hubSite, 'home-1');
      // As `openssl x509 -fingerprint -sha256` and `trowel pair` print it.
      final printed = File('test/hub_cert/fingerprint.txt').readAsStringSync();
      expect(seen.pin, printed.trim());

      final uri = hubUri(address, '/health');
      final right = await pinnedClient(seen.pin).get(uri);
      expect(right.statusCode, 200);
      await expectLater(
        pinnedClient(seen.pin.replaceFirst(RegExp('^..'), '00')).get(uri),
        throwsA(anything),
      );
    });
  });
}
