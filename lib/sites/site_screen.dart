import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../l10n/app_localizations.dart';
import '../zones/texts.dart';
import '../zones/zone_status.dart';
import 'lockout_screen.dart';
import 'site_data.dart';

/// Home: every zone of a site, and what is holding it back (APP-006).
class SiteScreen extends ConsumerStatefulWidget {
  const SiteScreen(this.id, {super.key});
  final String id;

  @override
  ConsumerState<SiteScreen> createState() => _SiteScreenState();
}

class _SiteScreenState extends ConsumerState<SiteScreen> {
  /// The lockout somebody chose to look past, to see the zones.
  Alarm? _closed;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final id = widget.id;
    final loaded = ref.watch(siteProvider(id));
    final profiles = ref.watch(profilesProvider(id)).value ?? const {};
    return Scaffold(
      appBar: AppBar(
        title: Text(loaded.value?.name ?? ''),
        actions: [
          for (final (icon, name, path) in [
            (Icons.notifications, s.alertsTitle, 'alerts'),
            (Icons.sensors, s.devicesTitle, 'devices'),
            (Icons.settings, s.settingsTitle, 'settings'),
          ])
            IconButton(
              icon: Icon(icon),
              tooltip: name,
              onPressed: () => context.go('/sites/$id/$path'),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(siteProvider(id).future),
        child: SiteBody(
          loaded: loaded,
          onRetry: () => ref.invalidate(siteProvider(id)),
          builder: (site) {
            final alarm = site.safety.lockedOut;
            if (alarm != null && !(_closed?.sameAs(alarm) ?? false)) {
              return [
                LockoutPanel(
                  site,
                  alarm,
                  onClose: () => setState(() => _closed = alarm),
                ),
              ];
            }
            return [
              SiteBanners(site),
              if (alarm != null)
                TextButton(
                  onPressed: () => setState(() => _closed = null),
                  child: Text(s.lockedOpen),
                ),
              if (site.zones.isEmpty) ListTile(title: Text(s.zonesEmpty)),
              for (final zone in site.zones)
                ZoneCard(
                  site: site,
                  zone: zone,
                  profile: profiles[zone.profileKey],
                ),
              TextButton.icon(
                icon: const Icon(Icons.add),
                onPressed: () => context.go('/sites/$id/add-zone'),
                label: Text(s.wizardTitle),
              ),
            ];
          },
        ),
      ),
    );
  }
}

/// A site that is loading, loaded, or older than it should be.
class SiteBody extends StatelessWidget {
  const SiteBody({
    required this.loaded,
    required this.onRetry,
    required this.builder,
    super.key,
  });
  final AsyncValue<Site> loaded;
  final VoidCallback onRetry;
  final List<Widget> Function(Site) builder;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final site = loaded.value;
    return ListView(
      padding: const EdgeInsets.all(16),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        if (loaded.error case final error?) ...[
          SiteBanner(
            icon: Icons.cloud_off,
            text: site == null ? siteErrorText(s, error) : s.bannerOld,
          ),
          TextButton(onPressed: onRetry, child: Text(s.retry)),
        ] else if (site == null)
          const LinearProgressIndicator(),
        if (site != null) ...builder(site),
      ],
    );
  }
}

class SiteBanners extends ConsumerWidget {
  const SiteBanners(this.site, {super.key});
  final Site site;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final now = ref.watch(nowProvider)();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (site.safety.lockedOut case final alarm?)
          SiteBanner(
            icon: Icons.report,
            title: s.lockedTitle,
            text: alarmText(s, alarm),
            urgent: true,
          )
        else if (site.safety.at == null)
          SiteBanner(icon: Icons.help_outline, text: s.bannerSafetyUnknown),
        if (site.holdUntil case final until?)
          SiteBanner(
            icon: Icons.pause_circle,
            text: until == 0
                ? s.bannerHold
                : s.bannerHoldUntil(whenText(context, until, now)),
          ),
        if (site.away) SiteBanner(icon: Icons.luggage, text: s.bannerAway),
      ],
    );
  }
}

class SiteBanner extends StatelessWidget {
  const SiteBanner({
    required this.icon,
    required this.text,
    this.title,
    this.urgent = false,
    super.key,
  });
  final IconData icon;
  final String? title;
  final String text;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final on = urgent ? colors.onErrorContainer : colors.onSecondaryContainer;
    return Card(
      color: urgent ? colors.errorContainer : colors.secondaryContainer,
      child: ListTile(
        leading: Icon(icon, color: on),
        textColor: on,
        title: Text(title ?? text),
        subtitle: title == null ? null : Text(text),
      ),
    );
  }
}

class ZoneCard extends StatelessWidget {
  const ZoneCard({
    required this.site,
    required this.zone,
    required this.profile,
    super.key,
  });
  final Site site;
  final Zone zone;
  final Profile? profile;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => context.go('/sites/${site.id}/zones/${zone.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(zone.name, style: Theme.of(context).textTheme.titleMedium),
            ZoneSummary(site: site, zone: zone, profile: profile),
          ],
        ),
      ),
    ),
  );
}

/// Moisture, status and what happens next.
class ZoneSummary extends StatelessWidget {
  const ZoneSummary({
    required this.site,
    required this.zone,
    required this.profile,
    super.key,
  });
  final Site site;
  final Zone zone;
  final Profile? profile;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final status = zoneStatus(zone, site.safety, profile);
    final color = statusColor(context, status);
    final pct = zone.state.moisturePct;
    final styles = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              pct == null ? s.moistureUnknown : s.moisturePct(pct.round()),
              style: styles.headlineMedium?.copyWith(
                // A day-old number must not look like a current one (DEC-011).
                color: zone.state.moistureStale
                    ? Theme.of(context).colorScheme.outline
                    : null,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Icon(statusIcon(status), color: color),
                Flexible(
                  child: Text(
                    statusText(s, status),
                    style: styles.titleSmall?.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ],
        ),
        Text(nextText(s, nextAction(site, zone, status))),
      ],
    );
  }
}
