// APP-006, APP-007, APP-021, APP-023, APP-024.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tendrix_app/app.dart';
import 'package:tendrix_app/auth/session.dart';
import 'package:tendrix_app/sites/site_data.dart';

import 'fakes.dart';

void main() {
  late FakeCanopy fake;
  final now = DateTime(2026, 12, 23, 12);
  final nowS = now.millisecondsSinceEpoch ~/ 1000;

  Future<void> open(
    WidgetTester tester,
    Map<String, Object?> site, {
    String? zone,
  }) async {
    fake.sites
      ..clear()
      ..add(site);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          canopyProvider.overrideWithValue(fake.client(MemoryStore('t'))),
          nowProvider.overrideWithValue(() => now),
        ],
        child: const TendrixApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Balcony'));
    await tester.pumpAndSettle();
    if (zone != null) {
      await tester.tap(find.text(zone));
      await tester.pumpAndSettle();
    }
  }

  setUp(() {
    fake = FakeCanopy(sites: [])..refresh = 't';
  });

  testWidgets('a card says how the zone is in words, not only in colour', (
    tester,
  ) async {
    await open(
      tester,
      siteJson(
        zones: [
          zoneJson(),
          zoneJson(id: 2, name: 'Dry pot', pct: 20),
          zoneJson(id: 3, name: 'Quiet pot', stale: true),
        ],
      ),
    );
    expect(find.text('Good'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.text('Too dry'), findsOneWidget);
    expect(find.text('Waiting for your OK to water'), findsOneWidget);
    expect(find.text('No recent reading'), findsOneWidget);
  });

  testWidgets('a lockout is impossible to miss', (tester) async {
    await open(
      tester,
      siteJson(
        zones: [zoneJson()],
        safety: {
          'locked_out': {'kind': 'leak', 'sensor': 1},
        },
      ),
    );
    expect(find.text('Watering stopped for safety'), findsOneWidget);
    expect(find.text('A leak sensor is wet.'), findsOneWidget);
    expect(find.text('Good'), findsNothing);
  });

  testWidgets('a hub that never reported is unknown, not safe', (tester) async {
    await open(tester, siteJson(safety: {'at': null}));
    expect(find.textContaining('has not reported its safety'), findsOneWidget);
  });

  testWidgets('hold and away are shown', (tester) async {
    await open(tester, siteJson(more: {'hold_until': 0, 'away': true}));
    expect(find.textContaining('until somebody resumes'), findsOneWidget);
    expect(find.text('Away mode is on.'), findsOneWidget);
  });

  testWidgets('it follows the hub, and says when it cannot', (tester) async {
    await open(tester, siteJson(zones: [zoneJson()]));
    fake.sites[0] = siteJson(zones: [zoneJson(pct: 20)]);
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.text('20 %'), findsOneWidget);

    fake.offline = true;
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.text('20 %'), findsOneWidget);
    expect(find.textContaining('may be out of date'), findsOneWidget);
  });

  testWidgets('the chart is described for a screen reader', (tester) async {
    fake
      ..points = [
        {'at': nowS - 3600, 'value': 31.0},
        {'at': nowS - 1800, 'value': 48.0},
        {'at': nowS - 60, 'value': 41.0},
      ]
      ..events = [
        eventJson(nowS - 1900, 'valve_closed', {'valve': 1, 'ran_s': 300}),
        eventJson(nowS - 1900, 'valve_closed', {'valve': 2, 'ran_s': 300}),
      ];
    final handle = tester.ensureSemantics();
    await open(tester, siteJson(zones: [zoneJson()]), zone: 'Basil pot');
    expect(
      find.bySemanticsLabel(
        'Moisture: lowest 31 %, highest 48 %, latest 41 %. Watered once.',
      ),
      findsOneWidget,
    );
    expect(find.text('Target 40–70 %'), findsOneWidget);
    expect(fake.lastReadings!.queryParameters['res'], 'raw');

    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    final asked = fake.lastReadings!.queryParameters;
    expect(asked['res'], 'hour');
    expect(asked['from'], '${nowS - 30 * 86400}');
    handle.dispose();
  });

  testWidgets('water now shows what Heartwood decided, not a guess', (
    tester,
  ) async {
    fake.results = [
      {'status': 'pending'},
      {'status': 'rejected', 'detail': 'frost'},
    ];
    await open(tester, siteJson(zones: [zoneJson()]), zone: 'Basil pot');
    final button = find.widgetWithText(FilledButton, 'Water for 5 min');
    await tester.scrollUntilVisible(button, 200);
    await tester.tap(button);
    await tester.pump();
    expect(find.text('Asking the hub…'), findsOneWidget);
    expect(find.text('The valve is open.'), findsNothing);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    await tester.pumpAndSettle(const Duration(milliseconds: 10));
    expect(find.text('Not done: it is freezing.'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  testWidgets('a dry Ask zone offers to approve; the mode can change', (
    tester,
  ) async {
    fake.results = [
      {'status': 'done'},
    ];
    await open(tester, siteJson(zones: [zoneJson(pct: 20)]), zone: 'Basil pot');
    final approve = find.text('OK, water it');
    await tester.scrollUntilVisible(approve, 200);
    await tester.tap(approve);
    await tester.pumpAndSettle(const Duration(milliseconds: 10));
    expect(fake.calls, contains('POST /v1/sites/s1/zones/1/approve'));

    final auto = find.text('Auto');
    await tester.scrollUntilVisible(auto, 200);
    await tester.tap(auto);
    await tester.pumpAndSettle(const Duration(milliseconds: 10));
    expect(fake.lastBody, {'mode': 'auto'});
  });

  testWidgets('usable at 200 % text on a small phone (APP-023)', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final handle = tester.ensureSemantics();
    await open(
      tester,
      siteJson(zones: [zoneJson(pct: 20)], more: {'hold_until': 0}),
    );
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));

    await tester.scrollUntilVisible(find.text('Basil pot'), 200);
    await tester.tap(find.text('Basil pot'));
    await tester.pumpAndSettle();
    // To the bottom: an overflow anywhere on the way fails the test.
    await tester.scrollUntilVisible(find.text('Auto'), 200);
    await tester.pumpAndSettle();
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });
}
