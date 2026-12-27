import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/auth_screens.dart';
import '../auth/session.dart';
import '../l10n/app_localizations.dart';

final sitesProvider = FutureProvider.autoDispose<List<Site>>(
  (ref) => ref.watch(canopyProvider).sites(),
  // Canopy limits sign-in calls (CLD-013); the person decides when to retry.
  retry: (_, _) => null,
);

/// The sites this account can see.
class SitesScreen extends ConsumerWidget {
  const SitesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.sitesTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: s.signOut,
            onPressed: () => ref.read(sessionProvider.notifier).signOut(),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(sitesProvider.future),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: switch (ref.watch(sitesProvider)) {
            AsyncData(value: []) => [ListTile(title: Text(s.sitesEmpty))],
            AsyncData(:final value) => [
              for (final site in value)
                ListTile(
                  title: Text(site.name),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.go('/sites/${site.id}'),
                ),
            ],
            AsyncError(:final error) => [
              ListTile(title: Text(errorText(s, error))),
              TextButton(
                onPressed: () => ref.invalidate(sitesProvider),
                child: Text(s.retry),
              ),
            ],
            _ => const [LinearProgressIndicator()],
          },
        ),
      ),
    );
  }
}
