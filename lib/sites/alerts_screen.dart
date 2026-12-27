import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/session.dart';
import '../l10n/app_localizations.dart';
import '../zones/texts.dart';
import '../zones/zone_status.dart';
import 'ask.dart';
import 'site_data.dart';
import 'site_screen.dart';

const _days = 7;

/// What the hub told people in the last week, newest first.
///
/// shortcut: Canopy sends at most 1000 events of all kinds together, so a very
/// busy garden shows fewer days; ask for one kind at a time if that happens.
final alertsProvider = FutureProvider.autoDispose
    .family<List<SiteEvent>, String>((ref, site) async {
      final to = ref.watch(nowProvider)().millisecondsSinceEpoch ~/ 1000;
      final all = await ref
          .watch(canopyProvider)
          .events(site, from: to - _days * 86400, to: to);
      return [
        for (final e in all)
          if (_icon(e.kind) != null) e,
      ]..sort((a, b) => b.at.compareTo(a.at));
    }, retry: (_, _) => null);

/// Null for what is history and not news, such as a valve opening.
IconData? _icon(String kind) => switch (kind) {
  'safety_alarm' => Icons.report,
  'lockout_cleared' => Icons.check_circle,
  'watering_suggested' || 'zone_dry' => Icons.water_drop_outlined,
  'waterlogged' => Icons.water,
  'no_reading' || 'sensor_stale' => Icons.sensors_off,
  'daily_limit_reached' || 'watering_blocked' => Icons.block,
  'fallback_watering' => Icons.schedule,
  _ => null,
};

String _text(Strings s, String kind, String zone) => switch (kind) {
  'safety_alarm' => s.lockedTitle,
  'lockout_cleared' => s.alertCleared,
  'watering_suggested' => s.alertSuggested(zone),
  'zone_dry' => s.alertDry(zone),
  'waterlogged' => s.alertWaterlogged(zone),
  'no_reading' => s.alertNoReading(zone),
  'sensor_stale' => s.alertStale(zone),
  'daily_limit_reached' => s.alertDailyLimit(zone),
  'watering_blocked' => s.alertBlocked(zone),
  'fallback_watering' => s.alertFallback(zone),
  _ => kind,
};

/// Notifications by day, with an approve button for what is still waiting for
/// one (APP-008).
class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen(this.siteId, {super.key});
  final String siteId;

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen>
    with AsksHub<AlertsScreen> {
  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final id = widget.siteId;
    final loaded = ref.watch(siteProvider(id));
    final alerts = ref.watch(alertsProvider(id));
    final profiles = ref.watch(profilesProvider(id)).value ?? const {};
    return Scaffold(
      appBar: AppBar(title: Text(s.alertsTitle)),
      body: SiteBody(
        loaded: loaded,
        onRetry: () => ref.invalidate(siteProvider(id)),
        builder: (site) => [
          answer,
          for (final zone in site.zones)
            if (nextAction(
                  site,
                  zone,
                  zoneStatus(zone, site.safety, profiles[zone.profileKey]),
                ) ==
                NextAction.needsOk)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Text(s.alertSuggested(zone.name)),
                      FilledButton(
                        onPressed: busy
                            ? null
                            : () => ask(
                                id,
                                (c) => c.approve(id, zone.id),
                                s.resultApproved,
                              ),
                        child: Text(s.approveZone(zone.name)),
                      ),
                    ],
                  ),
                ),
              ),
          ...switch (alerts) {
            AsyncData(value: []) => [Text(s.alertsEmpty)],
            AsyncData(:final value) => _byDay(context, site, value),
            AsyncError(:final error) => [
              Text(siteErrorText(s, error)),
              TextButton(
                onPressed: () => ref.invalidate(alertsProvider(id)),
                child: Text(s.retry),
              ),
            ],
            _ => const [LinearProgressIndicator()],
          },
        ],
      ),
    );
  }

  List<Widget> _byDay(BuildContext context, Site site, List<SiteEvent> alerts) {
    final s = Strings.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final out = <Widget>[];
    DateTime? day;
    for (final alert in alerts) {
      final at = DateTime.fromMillisecondsSinceEpoch(alert.at * 1000);
      if (!DateUtils.isSameDay(day, at)) {
        day = at;
        out.add(
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Semantics(
              header: true,
              child: Text(
                DateFormat.MMMMEEEEd(locale).format(at),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
          ),
        );
      }
      final zone = site.zones.where((z) => z.id == alert.zone).firstOrNull;
      out.add(
        ListTile(
          leading: Icon(_icon(alert.kind)),
          title: Text(_text(s, alert.kind, zone?.name ?? s.alertGoneZone)),
          subtitle: Text(DateFormat.jm(locale).format(at)),
          onTap: zone == null
              ? null
              : () => context.go('/sites/${site.id}/zones/${zone.id}'),
        ),
      );
    }
    return out;
  }
}
