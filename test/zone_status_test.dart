// APP-006: green, yellow or red, and what happens next.
import 'package:flutter_test/flutter_test.dart';
import 'package:tendrix_app/api/canopy.dart';
import 'package:tendrix_app/zones/zone_status.dart';

import 'fakes.dart';

const basil = Profile(key: 'basil', name: 'Basil', low: 40, high: 70);

Zone zone({
  double? pct = 50,
  bool stale = false,
  String mode = 'ask',
  Map<String, Object?> state = const {},
}) => Zone.fromJson(zoneJson(pct: pct, stale: stale, mode: mode, state: state));

void main() {
  const calm = Safety(at: 1);

  test('the target band decides between good, dry and too wet', () {
    ZoneStatus at(double pct) => zoneStatus(zone(pct: pct), calm, basil);
    expect(at(39.9), ZoneStatus.dry);
    expect(at(40), ZoneStatus.good);
    expect(at(70), ZoneStatus.good);
    expect(at(70.1), ZoneStatus.tooWet);
  });

  test('an old or missing reading is never shown as good (DEC-011)', () {
    expect(zoneStatus(zone(stale: true), calm, basil), ZoneStatus.noReading);
    expect(zoneStatus(zone(pct: null), calm, basil), ZoneStatus.noReading);
  });

  test('without a profile there is no verdict', () {
    expect(zoneStatus(zone(), calm, null), ZoneStatus.noTarget);
  });

  test('a safety stop and a valve fault outrank the moisture', () {
    expect(
      zoneStatus(zone(), const Safety(at: 1, faultedValves: [1]), basil),
      ZoneStatus.valveFault,
    );
    expect(
      zoneStatus(zone(), const Safety(at: 1, faultedValves: [2]), basil),
      ZoneStatus.good,
    );
    expect(
      zoneStatus(zone(), const Safety(at: 1, lockedOut: Alarm('leak')), basil),
      ZoneStatus.stopped,
    );
  });

  group('next action', () {
    NextAction next(Zone z, {int? hold, Safety safety = calm}) => nextAction(
      Site(id: 's', name: 's', holdUntil: hold),
      z,
      zoneStatus(z, safety, basil),
    );

    test('a dry zone depends on who decides', () {
      expect(next(zone(pct: 20, mode: 'watch')), NextAction.youDecide);
      expect(next(zone(pct: 20)), NextAction.needsOk);
      expect(
        next(zone(pct: 20, state: {'approved': true})),
        NextAction.approved,
      );
      expect(next(zone(pct: 20, mode: 'auto')), NextAction.waterSoon);
    });

    test('a hold stops the plan, but not what is under way', () {
      expect(next(zone(pct: 20, mode: 'auto'), hold: 0), NextAction.onHold);
      expect(
        next(zone(state: {'watering_now': true}), hold: 0),
        NextAction.watering,
      );
    });

    test('without a reading only Auto waters, and carefully (PRD-010)', () {
      expect(next(zone(stale: true, mode: 'auto')), NextAction.fallback);
      expect(next(zone(stale: true)), NextAction.waitForReading);
      expect(
        next(
          Zone.fromJson({
            ...zoneJson(stale: true, mode: 'auto'),
            'fallback': false,
          }),
        ),
        NextAction.waitForReading,
      );
    });

    test('a safety stop outranks everything', () {
      expect(
        next(
          zone(pct: 20, mode: 'auto', state: {'in_cycle': true}),
          safety: const Safety(at: 1, lockedOut: Alarm('leak')),
        ),
        NextAction.locked,
      );
    });
  });
}
