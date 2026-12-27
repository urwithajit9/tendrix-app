// APP-021, CLD-031: a command's real result.
import 'package:flutter_test/flutter_test.dart';
import 'package:tendrix_app/api/canopy.dart';
import 'package:tendrix_app/l10n/app_localizations_en.dart';
import 'package:tendrix_app/zones/history_chart.dart';
import 'package:tendrix_app/zones/texts.dart';

import 'fakes.dart';

void main() {
  late FakeCanopy fake;
  late Canopy canopy;

  setUp(() async {
    fake = FakeCanopy(sites: [siteJson()]);
    canopy = fake.client(MemoryStore());
    await canopy.login('a@b.c', 'correct horse');
  });

  test('waits until the hub has said what happened', () async {
    fake.results = [
      {'status': 'pending'},
      {'status': 'pending'},
      {'status': 'rejected', 'detail': 'daily_limit'},
    ];
    final result = await canopy.water('s1', 1, const Duration(minutes: 5));
    expect(fake.lastBody, {'duration_s': 300});
    expect(result.status, CommandStatus.rejected);
    expect(result.reason, 'daily_limit');
  });

  test('silence stays unknown: neither done nor refused', () async {
    fake.results = [
      {'status': 'pending'},
    ];
    final result = await canopy.approve('s1', 1);
    expect(result.status, CommandStatus.pending);
  });

  test(
    'losing the connection after sending does not read as not sent',
    () async {
      fake.results = [
        {'status': 'pending'},
      ];
      final asked = canopy.water('s1', 1, const Duration(minutes: 1));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      fake.offline = true;
      expect((await asked).status, CommandStatus.pending);
    },
  );

  test('being offline before sending is an error', () {
    fake.offline = true;
    expect(canopy.approve('s1', 1), throwsA(isA<OfflineException>()));
  });

  test('an expired token is renewed and the command sent once', () async {
    fake
      ..expireAccess()
      ..results = [
        {'status': 'done'},
      ];
    final result = await canopy.setMode('s1', 1, ZoneMode.auto);
    expect(result.status, CommandStatus.done);
    expect(fake.lastBody, {'mode': 'auto'});
    // Refused once for the old token, which Canopy did not act on.
    expect(
      fake.calls.where((c) => c == 'PUT /v1/sites/s1/zones/1/mode'),
      hasLength(2),
    );
  });

  group('in plain language', () {
    final s = StringsEn();
    String text(CommandStatus status, [String? reason]) =>
        resultText(s, CommandResult(status, reason), 'DONE');

    test('only a real "done" says done', () {
      expect(text(CommandStatus.done), 'DONE');
      expect(text(CommandStatus.pending), s.resultNoAnswer);
      // The hub forwarded it and heard nothing: it may have happened.
      expect(text(CommandStatus.rejected, 'no_answer'), s.resultNoAnswer);
    });

    test('every reason Heartwood gives has its own words', () {
      for (final reason in const [
        'lockout',
        'busy',
        'daily_limit',
        'frost',
        'tank_low',
        'tank_unknown',
        'unknown_valve',
        'already_open',
        'valve_fault',
        'valve_unreachable',
        'leak_sensing_offline',
      ]) {
        expect(
          text(CommandStatus.rejected, reason),
          isNot(contains(reason)),
          reason: reason,
        );
      }
    });

    test('a reason from a newer hub is shown, not hidden', () {
      expect(
        text(CommandStatus.rejected, 'moon_phase'),
        contains('moon_phase'),
      );
    });
  });

  test('a silent sensor leaves a hole in the line', () {
    const at = [0, 60, 120, 4000, 4060];
    final parts = HistoryPainter.stretches([
      for (final t in at) Point(t, 50),
    ], 1800);
    expect([for (final p in parts) p.length], [3, 2]);
  });
}
