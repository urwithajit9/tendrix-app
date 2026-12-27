// APP-005, APP-008…012, APP-020, APP-023, SAF-021.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tendrix_app/api/canopy.dart';
import 'package:tendrix_app/app.dart';
import 'package:tendrix_app/auth/session.dart';
import 'package:tendrix_app/settings/hub_screen.dart';
import 'package:tendrix_app/sites/devices_screen.dart';
import 'package:tendrix_app/sites/site_data.dart';

import 'fakes.dart';

void main() {
  late FakeCanopy fake;
  late FakeHub hub;
  late MemoryHubs hubs;
  final now = DateTime(2026, 12, 23, 12);
  final nowS = now.millisecondsSinceEpoch ~/ 1000;

  setUp(() {
    fake = FakeCanopy(sites: [])
      ..refresh = 't'
      ..results = [
        {'status': 'done'},
      ];
    hub = FakeHub();
    hubs = MemoryHubs();
  });

  Future<void> open(
    WidgetTester tester,
    Map<String, Object?> site,
    String path,
  ) async {
    fake.sites
      ..clear()
      ..add(site);
    final container = ProviderContainer(
      overrides: [
        canopyProvider.overrideWithValue(
          fake.client(MemoryStore('t'), hubs: hubs, hub: hub),
        ),
        nowProvider.overrideWithValue(() => now),
        lookAtHubProvider.overrideWithValue(
          (_) async => (hubSite: 'home', pin: 'AB:CD'),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TendrixApp(),
      ),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go('/sites/s1$path');
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    if (what.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        what,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle(const Duration(milliseconds: 10));
  }

  Map<String, Object?> locked(Map<String, Object?> alarm) =>
      siteJson(zones: [zoneJson()], safety: {'locked_out': alarm});

  group('lockout', () {
    final fixed = find.widgetWithText(FilledButton, "I've fixed it");
    bool enabled(WidgetTester tester) =>
        tester.widget<FilledButton>(fixed).onPressed != null;

    testWidgets('cannot be cleared until every item is ticked', (tester) async {
      await open(tester, locked({'kind': 'leak', 'sensor': 7}), '');
      expect(find.text('Leak sensor 7'), findsOneWidget);
      final items = find.byType(CheckboxListTile);
      expect(items, findsNWidgets(3));
      for (var i = 0; i < 3; i++) {
        expect(enabled(tester), isFalse, reason: '$i of 3 ticked');
        await tap(tester, items.at(i));
      }
      expect(enabled(tester), isTrue);
      // Unticking one takes it back.
      await tap(tester, items.at(0));
      expect(enabled(tester), isFalse);
      await tap(tester, items.at(0));

      fake.results = [
        {'status': 'rejected', 'detail': 'lockout'},
      ];
      await tap(tester, fixed);
      expect(fake.calls, contains('POST /v1/sites/s1/safety/reset'));
      expect(fake.lastBody, {'checklist_confirmed': true});
      expect(find.text('Watering is allowed again.'), findsNothing);
    });

    testWidgets('a new alarm starts a new checklist', (tester) async {
      await open(tester, locked({'kind': 'leak', 'sensor': 7}), '');
      for (var i = 0; i < 3; i++) {
        await tap(tester, find.byType(CheckboxListTile).at(i));
      }
      fake.sites[0] = locked({'kind': 'leak', 'sensor': 8});
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(find.text('Leak sensor 8'), findsOneWidget);
      expect(enabled(tester), isFalse);
    });

    testWidgets('names the zone, and still lets the zones be seen', (
      tester,
    ) async {
      await open(tester, locked({'kind': 'no_flow', 'valve': 1}), '');
      expect(find.text('Zone: Basil pot'), findsOneWidget);
      await tap(tester, find.text('Show my zones'));
      expect(find.text('Watering stopped for safety'), findsOneWidget);
      expect(find.text('Basil pot'), findsOneWidget);
      await tap(tester, find.text('What to check'));
      expect(find.byType(CheckboxListTile), findsNWidgets(3));
    });
  });

  testWidgets('alerts are grouped by day and leave history out', (
    tester,
  ) async {
    fake.events = [
      eventJson(nowS - 60, 'watering_suggested', {'zone': 1}),
      eventJson(nowS - 120, 'valve_closed', {'valve': 1, 'ran_s': 3}),
      eventJson(nowS - 86400, 'sensor_stale', {'zone': 9}),
    ];
    await open(tester, siteJson(zones: [zoneJson(pct: 20)]), '/alerts');
    expect(find.text('Wednesday, December 23'), findsOneWidget);
    expect(find.text('Tuesday, December 22'), findsOneWidget);
    expect(
      find.text('The sensor of a removed zone stopped reporting'),
      findsOneWidget,
    );
    expect(find.byType(ListTile), findsNWidgets(2));

    await tap(tester, find.text('OK, water Basil pot'));
    expect(fake.calls, contains('POST /v1/sites/s1/zones/1/approve'));
    expect(find.textContaining('Approved.'), findsOneWidget);
  });

  testWidgets('an old proposal offers nothing to approve', (tester) async {
    fake.events = [
      eventJson(nowS - 60, 'watering_suggested', {'zone': 1}),
    ];
    await open(tester, siteJson(zones: [zoneJson()]), '/alerts');
    expect(find.text('Basil pot needs water'), findsOneWidget);
    expect(find.text('OK, water Basil pot'), findsNothing);
  });

  test('days left counts what was used, not what was refilled', () {
    List<Point> levels(List<double> pct) => [
      for (final (i, p) in pct.indexed) Point(i * 86400, p),
    ];
    // 10 % a day, with a refill in the middle.
    expect(tankDaysLeft(levels([50, 40, 90, 80])), 12);
    expect(tankDaysLeft(levels([80, 80.5, 80])), isNull);
    expect(tankDaysLeft(levels([80])), isNull);
    expect(tankDaysLeft([]), isNull);
  });

  testWidgets('devices show battery and signal in words', (tester) async {
    fake.points = [
      {'at': nowS - 86400 * 2, 'value': 50.0},
      {'at': nowS, 'value': 30.0},
    ];
    Map<String, Object?> device(String name, int mv, int dbm) => {
      'id': name,
      'name': name,
      'kind': 'root',
      'fw_version': '0.1.0',
      'online': mv > 3500,
      'last_seen': nowS - 60,
      'battery_mv': mv,
      'rssi_dbm': dbm,
    };
    await open(
      tester,
      siteJson(
        more: {
          'devices': [device('Root A', 3700, -60), device('Root B', 3400, -90)],
        },
      ),
      '/devices',
    );
    expect(find.text('Tank: 30 %'), findsOneWidget);
    expect(find.textContaining('About 3 days of water left'), findsOneWidget);
    expect(find.textContaining('Battery 3.7 V'), findsOneWidget);
    expect(find.textContaining('Battery low: 3.4 V'), findsOneWidget);
    expect(find.textContaining('Weak signal: -90 dBm'), findsOneWidget);
  });

  testWidgets('hold, resume and away ask the hub', (tester) async {
    await open(tester, siteJson(), '/settings');
    await tap(tester, find.text('Stop for 24 hours'));
    expect(fake.lastBody, {'until': nowS + 86400});
    expect(find.text('Stopped. Nothing is watered.'), findsOneWidget);
    await tap(tester, find.text('Away mode'));
    expect(fake.lastBody, {'away': true});

    fake.sites[0] = siteJson(more: {'hold_until': 0, 'away': true});
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Allow watering again'));
    expect(fake.calls, contains('DELETE /v1/sites/s1/hold'));
  });

  group('members', () {
    Map<String, Object?> person(String email, String role) => {
      'account_id': email,
      'email': email,
      'role': role,
      'expires_at': null,
    };

    testWidgets('an owner invites a guest and removes with a question', (
      tester,
    ) async {
      fake.members = [person('a@x.org', 'owner'), person('b@x.org', 'guest')];
      await open(tester, siteJson(), '/settings/members');
      await tester.enterText(find.byType(TextFormField), 'c@x.org');
      await tap(tester, find.widgetWithText(FilledButton, 'Add'));
      expect(fake.lastBody, {'email': 'c@x.org', 'role': 'guest'});

      await tap(tester, find.byTooltip('Remove b@x.org'));
      await tap(tester, find.text('Cancel'));
      expect(fake.calls.where((c) => c.startsWith('DELETE')), isEmpty);
      await tap(tester, find.byTooltip('Remove b@x.org'));
      await tap(tester, find.widgetWithText(TextButton, 'Remove'));
      expect(fake.calls, contains('DELETE /v1/sites/s1/members/b@x.org'));
    });

    testWidgets('the last owner stays', (tester) async {
      fake.members = [person('a@x.org', 'owner')];
      await open(tester, siteJson(), '/settings/members');
      await tap(tester, find.byTooltip('Remove a@x.org'));
      await tap(tester, find.widgetWithText(TextButton, 'Remove'));
      expect(find.text('The last owner cannot be removed.'), findsOneWidget);
    });

    testWidgets('a guest is told why there is no list', (tester) async {
      fake.members = null;
      await open(tester, siteJson(), '/settings/members');
      expect(find.textContaining('Only an owner'), findsOneWidget);
    });
  });

  group('zone wizard', () {
    Future<void> create(WidgetTester tester) async {
      await open(tester, siteJson(zones: [zoneJson()]), '/add-zone');
      await tap(tester, find.text('Choose the plant'));
      await tester.enterText(find.byType(TextField), 'min');
      await tester.pumpAndSettle();
      expect(find.text('Basil'), findsNothing);
      await tap(tester, find.text('Mint'));
      for (final field in [0, 1]) {
        await tap(tester, find.byType(DropdownButtonFormField<int>).at(field));
        // Zone 1 has sensor 1 and valve 1 already.
        expect(find.text('1'), findsNothing);
        await tester.tap(find.text('2').last);
        await tester.pumpAndSettle();
      }
      await tap(tester, find.text('Create the zone'));
      expect(fake.lastBody, {
        'id': 2,
        'name': 'Mint',
        'profile_key': 'mint',
        'valve': 2,
      });
    }

    testWidgets('creates, tests the flow and starts in Ask', (tester) async {
      await create(tester);
      fake.points = [
        {'at': nowS, 'value': 1.8},
      ];
      await tap(tester, find.text('Open the valve for 30 seconds'));
      expect(fake.calls, contains('POST /v1/sites/s1/zones/2/water'));
      expect(fake.lastBody, {'duration_s': 30});
      expect(find.text('Water is flowing.'), findsOneWidget);
      expect(fake.lastReadings!.queryParameters['kind'], '7');

      await tap(tester, find.text('Finish'));
      expect(fake.lastBody, {'mode': 'ask'});
    });

    testWidgets('a dry pipe and a missing meter are told apart', (
      tester,
    ) async {
      await create(tester);
      final test = find.text('Open the valve for 30 seconds');
      await tap(tester, test);
      expect(find.textContaining('No flow meter has reported'), findsOneWidget);
      fake.points = [
        {'at': nowS, 'value': 0.0},
      ];
      await tap(tester, test);
      expect(find.textContaining('saw no water'), findsOneWidget);
    });

    testWidgets('a valve that did not open is not called a dry pipe', (
      tester,
    ) async {
      await create(tester);
      fake.results = [
        {'status': 'rejected', 'detail': 'frost'},
      ];
      await tap(tester, find.text('Open the valve for 30 seconds'));
      expect(find.text('Not done: it is freezing.'), findsOneWidget);
      expect(fake.lastReadings, isNull);
    });
  });

  testWidgets('a hub is paired only after its fingerprint was shown', (
    tester,
  ) async {
    await open(tester, siteJson(), '/settings/hub');
    await tester.enterText(find.byType(TextField).at(0), 'hub.test');
    await tester.enterText(find.byType(TextField).at(1), 'wrong');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Find the hub'));
    expect(find.text('AB:CD'), findsOneWidget);
    expect(hub.calls, isEmpty, reason: 'the token went to a stranger');

    await tap(tester, find.text('It is the same. Connect'));
    expect(find.text('The hub does not accept this token.'), findsOneWidget);
    expect(hubs.hubs, isEmpty);

    await tester.enterText(find.byType(TextField).at(1), 'hub-token');
    await tester.pumpAndSettle();
    await tap(tester, find.text('It is the same. Connect'));
    expect(hubs.hubs.single.hubSite, 'home');
    await tap(tester, find.text('Forget this hub'));
    expect(hubs.hubs, isEmpty);
  });

  for (final path in [
    '',
    '/alerts',
    '/devices',
    '/add-zone',
    '/settings',
    '/settings/members',
    '/settings/hub',
    '/zones/1',
    'lockout',
  ]) {
    testWidgets('"$path" works at 200 % text with a screen reader (APP-023)', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(320, 568)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final handle = tester.ensureSemantics();
      fake
        ..members = [
          {
            'account_id': 'a',
            'email': 'a-rather-long-address@example.com',
            'role': 'guest',
            'expires_at': nowS,
          },
        ]
        ..points = [
          {'at': nowS - 86400 * 2, 'value': 50.0},
          {'at': nowS - 60, 'value': 30.0},
        ]
        ..events = [
          eventJson(nowS - 60, 'fallback_watering', {'zone': 1}),
        ];
      final lockout = path == 'lockout';
      await open(
        tester,
        lockout
            ? locked({'kind': 'leak', 'sensor': 1})
            : siteJson(
                zones: [zoneJson(pct: 20)],
                more: {
                  'devices': [
                    {
                      'id': 'a',
                      'name': 'Root in the big pot',
                      'kind': 'root',
                      'fw_version': '0.1.0',
                      'online': true,
                      'battery_mv': 3300,
                      'rssi_dbm': -90,
                    },
                  ],
                },
              ),
        lockout ? '' : path,
      );
      // An overflow anywhere on the way down fails the test by itself.
      final page = tester.state<ScrollableState>(find.byType(Scrollable).first);
      while (true) {
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        final p = page.position;
        if (p.pixels >= p.maxScrollExtent) break;
        p.jumpTo((p.pixels + 400).clamp(0, p.maxScrollExtent));
        await tester.pumpAndSettle();
      }
      handle.dispose();
    });
  }
}
