// P4-T08: the app's client against a real hub, with Canopy out of reach.
// Skipped unless HUB_ADDRESS and HUB_TOKEN are set. In ../tendrix, `make dev`
// prints the hub's port and `trowel pair` makes the token:
//   HUB_ADDRESS=127.0.0.1:41234 HUB_TOKEN=… flutter test test/live_hub_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tendrix_app/api/canopy.dart';
import 'package:tendrix_app/hub/hub.dart';
import 'package:tendrix_app/l10n/app_localizations.dart';
import 'package:tendrix_app/zones/texts.dart';

import 'fakes.dart';

void main() {
  final address = Platform.environment['HUB_ADDRESS'];
  final token = Platform.environment['HUB_TOKEN'];

  test('without the internet, the hub is seen and controlled', () async {
    final found = (await lookAtHub(address!))!;
    HubLink link(String token) => HubLink(
      site: 'canopy-id',
      name: 'Home',
      hubSite: found.hubSite,
      address: address,
      token: token,
      pin: found.pin,
    );
    final hubs = MemoryHubs([link(token!)]);
    final canopy = Canopy(
      // Nothing listens here.
      base: Uri.parse('http://127.0.0.1:9'),
      store: MemoryStore('t'),
      client: http.Client(),
      hubStore: hubs,
    );
    await expectLater(
      canopy.tryHub(link('not-the-token')),
      throwsA(isA<CanopyException>().having((e) => e.status, 'status', 401)),
    );

    expect((await canopy.sites()).single.id, 'canopy-id');
    expect((await canopy.profiles('canopy-id')).length, greaterThan(30));
    expect((await canopy.hold('canopy-id')).status, CommandStatus.done);
    expect((await canopy.site('canopy-id')).holdUntil, 0);
    expect((await canopy.resume('canopy-id')).status, CommandStatus.done);
    final away = await canopy.setAway('canopy-id', away: true);
    expect(away.status, CommandStatus.done);
    final site = await canopy.site('canopy-id');
    expect((site.holdUntil, site.away), (null, true));
    await canopy.setAway('canopy-id', away: false);

    // `make dev` has no valve controller, so Heartwood must refuse to open a
    // valve, and its reason must get here.
    final made = await pinnedClient(found.pin).post(
      hubUri(address, '/sites/${found.hubSite}/zones'),
      headers: {
        'authorization': 'Bearer $token',
        'content-type': 'application/json',
      },
      body: jsonEncode({
        ...zoneJson(),
        'outdoor': false,
        'windows': <Object?>[],
        'pulse_s': 60,
        'soak_s': 600,
        'max_daily_s': 1800,
        'stale_after_s': 7200,
        'rain_skip_mm': 5.0,
        'heat_boost_at_c': 35.0,
        'heat_boost_pct': 0.0,
      }),
    );
    expect(made.statusCode, 202, reason: made.body);
    // Cambium takes it up on its own time.
    await Future<void>.delayed(const Duration(seconds: 2));
    final watered = await canopy.water(
      'canopy-id',
      1,
      const Duration(minutes: 1),
    );
    expect(watered.status, CommandStatus.rejected);
    // ignore: avoid_print
    print('Heartwood said: ${watered.reason}');
    expect(
      resultText(lookupStrings(const Locale('en')), watered, ''),
      startsWith('Not done'),
    );
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final kind in ReadingKind.values) {
      await canopy.readings(
        'canopy-id',
        hubSensor,
        kind,
        from: now - 60,
        to: now,
        hourly: false,
      );
    }
  }, skip: address == null ? 'HUB_ADDRESS is not set' : false);
}
