// What a zone's numbers mean to a person (APP-006). No widgets here.
import '../api/models.dart';

enum ZoneStatus {
  /// Green: moisture is where this plant wants it.
  good,

  /// Yellow: out of range, or nobody knows.
  dry,
  tooWet,
  noReading,

  /// The profile is not in the Almanac, so there is nothing to compare with.
  noTarget,

  /// Red: this zone cannot be watered until somebody looks.
  valveFault,
  stopped,
}

ZoneStatus zoneStatus(Zone zone, Safety safety, Profile? profile) {
  if (safety.lockedOut != null) return ZoneStatus.stopped;
  if (safety.faultedValves.contains(zone.valve)) return ZoneStatus.valveFault;
  final pct = zone.state.moisturePct;
  if (pct == null || zone.state.moistureStale) return ZoneStatus.noReading;
  if (profile == null) return ZoneStatus.noTarget;
  if (pct < profile.low) return ZoneStatus.dry;
  if (pct > profile.high) return ZoneStatus.tooWet;
  return ZoneStatus.good;
}

/// What happens next, as far as the hub's rules say.
enum NextAction {
  locked,
  fault,
  watering,
  soaking,
  onHold,
  approved,
  needsOk,
  youDecide,
  waterSoon,

  /// Auto waters a zone without readings on a cautious schedule (PRD-010).
  fallback,
  waitForReading,
  none,
}

NextAction nextAction(Site site, Zone zone, ZoneStatus status) {
  final state = zone.state;
  if (status == ZoneStatus.stopped) return NextAction.locked;
  if (status == ZoneStatus.valveFault) return NextAction.fault;
  if (state.wateringNow) return NextAction.watering;
  if (site.holdUntil != null) return NextAction.onHold;
  if (state.inCycle) return NextAction.soaking;
  if (status == ZoneStatus.noReading) {
    return zone.mode == ZoneMode.auto && zone.fallback
        ? NextAction.fallback
        : NextAction.waitForReading;
  }
  if (status != ZoneStatus.dry) return NextAction.none;
  return switch (zone.mode) {
    ZoneMode.watch => NextAction.youDecide,
    ZoneMode.ask when state.approved => NextAction.approved,
    ZoneMode.ask => NextAction.needsOk,
    ZoneMode.auto => NextAction.waterSoon,
  };
}
