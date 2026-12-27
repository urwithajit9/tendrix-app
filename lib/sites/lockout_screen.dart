import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../l10n/app_localizations.dart';
import '../zones/texts.dart';
import 'ask.dart';

/// What a person has to look at before watering may start again (SAF-021).
List<String> checklist(Strings s, Alarm alarm) => switch (alarm.kind) {
  'leak' => [s.checkLeakFound, s.checkSensorDry, s.checkFittings],
  'unexpected_flow' => [s.checkFittings, s.checkValvesClose, s.checkNoTap],
  'no_flow' => [s.checkSupplyOpen, s.checkPipeClear, s.checkValveWired],
  'state_lost' ||
  'engine_silent' => [s.checkNothingWet, s.checkValvesClose, s.checkHubSteady],
  _ => [s.checkNothingWet, s.checkFittings, s.checkCauseGone],
};

/// Fills the screen while a site is locked out (APP-009).
class LockoutPanel extends ConsumerStatefulWidget {
  const LockoutPanel(this.site, this.alarm, {required this.onClose, super.key});
  final Site site;
  final Alarm alarm;

  /// To the zones, which stay locked.
  final VoidCallback onClose;

  @override
  ConsumerState<LockoutPanel> createState() => _LockoutPanelState();
}

class _LockoutPanelState extends ConsumerState<LockoutPanel>
    with AsksHub<LockoutPanel> {
  final _ticked = <int>{};

  @override
  void didUpdateWidget(LockoutPanel old) {
    super.didUpdateWidget(old);
    // Something else is wrong now, and nobody has looked at that yet.
    if (!old.alarm.sameAs(widget.alarm)) _ticked.clear();
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final colors = Theme.of(context).colorScheme;
    final styles = Theme.of(context).textTheme;
    final alarm = widget.alarm;
    final items = checklist(s, alarm);
    final zone = widget.site.zones
        .where((z) => z.valve == alarm.valve)
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Icon(Icons.report, size: 64, color: colors.error),
        Semantics(
          header: true,
          child: Text(
            s.lockedTitle,
            style: styles.headlineMedium?.copyWith(color: colors.error),
          ),
        ),
        Text(alarmText(s, alarm), style: styles.titleMedium),
        if (alarm.sensor case final sensor?) Text(s.lockedAtSensor(sensor)),
        if (alarm.valve case final valve?)
          Text(
            zone == null ? s.lockedAtValve(valve) : s.lockedAtZone(zone.name),
          ),
        Text(s.checkFirst, style: styles.titleMedium),
        for (final (i, item) in items.indexed)
          CheckboxListTile(
            value: _ticked.contains(i),
            onChanged: busy
                ? null
                : (on) => setState(
                    () => on ?? false ? _ticked.add(i) : _ticked.remove(i),
                  ),
            title: Text(item),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        answer,
        FilledButton(
          onPressed: busy || _ticked.length < items.length
              ? null
              : () => ask(
                  widget.site.id,
                  (c) => c.resetLockout(widget.site.id),
                  s.resultReset,
                ),
          child: Text(s.lockedFixed),
        ),
        TextButton(onPressed: widget.onClose, child: Text(s.lockedShowZones)),
      ],
    );
  }
}
