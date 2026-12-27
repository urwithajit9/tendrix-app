import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../sites/ask.dart';
import '../sites/site_data.dart';
import '../sites/site_screen.dart';

/// Hold, Away, people and the hub of one site (APP-011).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen(this.siteId, {super.key});
  final String siteId;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with AsksHub<SettingsScreen> {
  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final id = widget.siteId;
    final now = ref.watch(nowProvider)().millisecondsSinceEpoch ~/ 1000;
    return Scaffold(
      appBar: AppBar(title: Text(s.settingsTitle)),
      body: SiteBody(
        loaded: ref.watch(siteProvider(id)),
        onRetry: () => ref.invalidate(siteProvider(id)),
        builder: (site) => [
          SiteBanners(site),
          answer,
          const SizedBox(height: 8),
          if (site.holdUntil != null)
            FilledButton(
              onPressed: busy
                  ? null
                  : () => ask(id, (c) => c.resume(id), s.resultResumed),
              child: Text(s.resume),
            )
          else ...[
            FilledButton(
              onPressed: busy
                  ? null
                  : () => ask(id, (c) => c.hold(id), s.resultHeld),
              child: Text(s.hold),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => ask(
                      id,
                      (c) => c.hold(id, until: now + 86400),
                      s.resultHeld,
                    ),
              child: Text(s.holdDay),
            ),
          ],
          SwitchListTile(
            value: site.away,
            onChanged: busy
                ? null
                : (on) => ask(id, (c) => c.setAway(id, away: on), s.resultAway),
            title: Text(s.away),
            subtitle: Text(s.awayHelp),
          ),
          ListTile(
            leading: const Icon(Icons.group),
            title: Text(s.membersTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.go('/sites/$id/settings/members'),
          ),
          ListTile(
            leading: const Icon(Icons.home),
            title: Text(s.hubTitle),
            subtitle: Text(s.hubHelp),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.go('/sites/$id/settings/hub'),
          ),
        ],
      ),
    );
  }
}
