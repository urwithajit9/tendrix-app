// The words, icon and colour for what the hub reports. Colour never stands
// alone: every status has its own icon and text (APP-024).
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/auth_screens.dart';
import '../l10n/app_localizations.dart';
import 'zone_status.dart';

String statusText(Strings s, ZoneStatus status) => switch (status) {
  ZoneStatus.good => s.statusGood,
  ZoneStatus.dry => s.statusDry,
  ZoneStatus.tooWet => s.statusTooWet,
  ZoneStatus.noReading => s.statusNoReading,
  ZoneStatus.noTarget => s.statusNoTarget,
  ZoneStatus.valveFault => s.statusValveFault,
  ZoneStatus.stopped => s.statusStopped,
};

IconData statusIcon(ZoneStatus status) => switch (status) {
  ZoneStatus.good => Icons.check_circle,
  ZoneStatus.dry => Icons.water_drop_outlined,
  ZoneStatus.tooWet => Icons.water,
  ZoneStatus.noReading => Icons.sensors_off,
  ZoneStatus.noTarget => Icons.help_outline,
  ZoneStatus.valveFault => Icons.build_circle,
  ZoneStatus.stopped => Icons.report,
};

Color statusColor(BuildContext context, ZoneStatus status) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (status) {
    ZoneStatus.good => dark ? const Color(0xFF7BD8A0) : const Color(0xFF1B6B3A),
    ZoneStatus.valveFault ||
    ZoneStatus.stopped => Theme.of(context).colorScheme.error,
    _ => dark ? const Color(0xFFFFCC66) : const Color(0xFF7A5200),
  };
}

String nextText(Strings s, NextAction next) => switch (next) {
  NextAction.locked => s.nextLocked,
  NextAction.fault => s.nextFault,
  NextAction.watering => s.nextWatering,
  NextAction.soaking => s.nextSoaking,
  NextAction.onHold => s.nextOnHold,
  NextAction.approved => s.nextApproved,
  NextAction.needsOk => s.nextNeedsOk,
  NextAction.youDecide => s.nextYouDecide,
  NextAction.waterSoon => s.nextWaterSoon,
  NextAction.fallback => s.nextFallback,
  NextAction.waitForReading => s.nextWaitForReading,
  NextAction.none => s.nextNone,
};

String alarmText(Strings s, Alarm alarm) => switch (alarm.kind) {
  'leak' => s.alarmLeak,
  'unexpected_flow' => s.alarmUnexpectedFlow,
  'no_flow' => s.alarmNoFlow,
  'tank_low' => s.alarmTankLow,
  'engine_silent' => s.alarmEngineSilent,
  'frost' => s.alarmFrost,
  'stem_unreachable' => s.alarmStemUnreachable,
  'guard_offline' => s.alarmGuardOffline,
  'state_lost' => s.alarmStateLost,
  _ => s.alarmOther,
};

/// What became of a command, in plain language (APP-021). The reasons are
/// listed in spec 06 §6.7.
String resultText(Strings s, CommandResult result, String done) =>
    switch (result) {
      CommandResult(status: CommandStatus.done) => done,
      CommandResult(status: CommandStatus.pending) ||
      // The hub passed it on and heard nothing, so it may have happened.
      CommandResult(reason: 'no_answer') => s.resultNoAnswer,
      CommandResult(:final reason) => switch (reason) {
        'lockout' => s.rejectLockout,
        'busy' => s.rejectBusy,
        'daily_limit' => s.rejectDailyLimit,
        'frost' => s.rejectFrost,
        'tank_low' => s.rejectTankLow,
        'tank_unknown' => s.rejectTankUnknown,
        'already_open' => s.rejectAlreadyOpen,
        'valve_fault' => s.rejectValveFault,
        'valve_unreachable' => s.rejectValveUnreachable,
        'leak_sensing_offline' => s.rejectLeakSensingOffline,
        'unknown_zone' || 'unknown_valve' => s.rejectUnknownZone,
        'not_delivered' ||
        'not_persisted' ||
        'not_stored' ||
        'expired' => s.rejectNotDelivered,
        _ => s.rejectOther(reason ?? '?'),
      },
    };

/// As [errorText], once somebody is signed in: a refusal is about the site.
String siteErrorText(Strings s, Object error) => switch (error) {
  CanopyException(status: 403) => s.errorNotAllowed,
  _ => errorText(s, error),
};

/// "14:05" today, "3 Dec 14:05" otherwise, in the phone's time zone.
String whenText(BuildContext context, int unixS, DateTime now) {
  final at = DateTime.fromMillisecondsSinceEpoch(unixS * 1000);
  final locale = Localizations.localeOf(context).toLanguageTag();
  final time = DateFormat.jm(locale).format(at);
  return DateUtils.isSameDay(at, now)
      ? time
      : '${DateFormat.MMMd(locale).format(at)}, $time';
}
