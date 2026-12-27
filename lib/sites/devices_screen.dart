import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/session.dart';
import '../l10n/app_localizations.dart';
import '../zones/texts.dart';
import 'site_data.dart';
import 'site_screen.dart';

/// Below this a battery has weeks left (`battery.rs` in the firmware).
const lowBatteryMv = 3500;

/// Hourly tank levels of the last week, oldest first. Empty without a tank.
final tankProvider = FutureProvider.autoDispose.family<List<Point>, String>((
  ref,
  site,
) async {
  final to = ref.watch(nowProvider)().millisecondsSinceEpoch ~/ 1000;
  final points = await ref
      .watch(canopyProvider)
      .readings(
        site,
        hubSensor,
        ReadingKind.tank,
        from: to - 7 * 86400,
        to: to,
        hourly: true,
      );
  return points..sort((a, b) => a.at.compareTo(b.at));
}, retry: (_, _) => null);

/// How long the water lasts at the rate of the last week, or null when there
/// is too little to go by. Only falls count: a refill is not negative use.
int? tankDaysLeft(List<Point> points) {
  if (points.length < 2) return null;
  final days = (points.last.at - points.first.at) / 86400;
  if (days < 1) return null;
  var used = 0.0;
  for (var i = 1; i < points.length; i++) {
    final fell = points[i - 1].value - points[i].value;
    if (fell > 0) used += fell;
  }
  // Less than this is the sensor's own noise.
  if (used < 2) return null;
  return (points.last.value / (used / days)).floor();
}

/// Every device of a site, and its tank (APP-010, APP-012).
class DevicesScreen extends ConsumerWidget {
  const DevicesScreen(this.siteId, {super.key});
  final String siteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final now = ref.watch(nowProvider)();
    final tank = ref.watch(tankProvider(siteId)).value ?? const [];
    return Scaffold(
      appBar: AppBar(title: Text(s.devicesTitle)),
      body: SiteBody(
        loaded: ref.watch(siteProvider(siteId)),
        onRetry: () => ref.invalidate(siteProvider(siteId)),
        builder: (site) => [
          if (tank.lastOrNull case final last?)
            Card(
              child: ListTile(
                leading: const Icon(Icons.propane_tank),
                title: Text(s.tankLevel(last.value.round())),
                subtitle: Text(
                  [
                    if (tankDaysLeft(tank) case final days?) s.tankDays(days),
                    s.lastSeen(whenText(context, last.at, now)),
                  ].join('\n'),
                ),
              ),
            ),
          if (site.devices.isEmpty) Text(s.devicesEmpty),
          for (final d in site.devices)
            Card(
              child: ListTile(
                leading: Icon(d.online ? Icons.sensors : Icons.sensors_off),
                title: Text(d.name),
                subtitle: Text(
                  [
                    d.online ? s.deviceOnline : s.deviceOffline,
                    switch (d.lastSeen) {
                      null => s.neverSeen,
                      final at => s.lastSeen(whenText(context, at, now)),
                    },
                    if (d.batteryMv case final mv?)
                      mv <= lowBatteryMv
                          ? s.batteryLow((mv / 1000).toStringAsFixed(1))
                          : s.battery((mv / 1000).toStringAsFixed(1)),
                    if (d.rssiDbm case final dbm?)
                      // Below -80 dBm frames start to get lost.
                      dbm < -80 ? s.signalWeak(dbm) : s.signal(dbm),
                    s.firmware(d.fwVersion),
                  ].join('\n'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
