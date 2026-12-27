import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'auth/auth_screens.dart';
import 'auth/session.dart';
import 'l10n/app_localizations.dart';
import 'settings/hub_screen.dart';
import 'settings/members_screen.dart';
import 'settings/settings_screen.dart';
import 'sites/alerts_screen.dart';
import 'sites/devices_screen.dart';
import 'sites/site_screen.dart';
import 'sites/sites_screen.dart';
import 'zones/zone_screen.dart';
import 'zones/zone_wizard.dart';

const _signingIn = {'/sign-in', '/register', '/reset'};

final routerProvider = Provider<GoRouter>((ref) {
  final changed = ValueNotifier(0);
  ref.listen(sessionProvider, (_, _) => changed.value++);
  final router = GoRouter(
    refreshListenable: changed,
    redirect: (_, state) {
      final session = ref.read(sessionProvider);
      // Still reading the token store: a moment, at start only.
      if (session.isLoading) return null;
      final signedIn = session.value ?? false;
      final signingIn = _signingIn.contains(state.matchedLocation);
      if (!signedIn && !signingIn) return '/sign-in';
      if (signedIn && signingIn) return '/';
      return null;
    },
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => const _SignedIn(SitesScreen()),
        routes: [
          GoRoute(
            path: 'sites/:site',
            builder: (_, state) =>
                _SignedIn(SiteScreen(state.pathParameters['site']!)),
            routes: [
              for (final (path, screen) in <(String, Widget Function(String))>[
                ('alerts', AlertsScreen.new),
                ('devices', DevicesScreen.new),
                ('add-zone', ZoneWizard.new),
              ])
                GoRoute(
                  path: path,
                  builder: (_, state) =>
                      _SignedIn(screen(state.pathParameters['site']!)),
                ),
              GoRoute(
                path: 'settings',
                builder: (_, state) =>
                    _SignedIn(SettingsScreen(state.pathParameters['site']!)),
                routes: [
                  GoRoute(
                    path: 'members',
                    builder: (_, state) =>
                        _SignedIn(MembersScreen(state.pathParameters['site']!)),
                  ),
                  GoRoute(
                    path: 'hub',
                    builder: (_, state) =>
                        _SignedIn(HubScreen(state.pathParameters['site']!)),
                  ),
                ],
              ),
              GoRoute(
                path: r'zones/:zone(\d+)',
                builder: (_, state) => _SignedIn(
                  ZoneScreen(
                    state.pathParameters['site']!,
                    int.parse(state.pathParameters['zone']!),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/sign-in',
        builder: (_, _) => const AuthScreen(AuthForm.signIn, key: Key('in')),
      ),
      GoRoute(
        path: '/register',
        builder: (_, _) => const AuthScreen(AuthForm.register, key: Key('new')),
      ),
      GoRoute(
        path: '/reset',
        builder: (_, _) => const AuthScreen(AuthForm.reset, key: Key('reset')),
      ),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    changed.dispose();
  });
  return router;
});

class _SignedIn extends ConsumerWidget {
  const _SignedIn(this.screen);
  final Widget screen;

  // Nothing is asked of Canopy until it is known that somebody is signed in.
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(sessionProvider).value ?? false ? screen : const Scaffold();
}

class TendrixApp extends ConsumerWidget {
  const TendrixApp({super.key});

  static const _green = Color(0xFF0F4A3A);

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    onGenerateTitle: (context) => Strings.of(context).appName,
    theme: ThemeData(colorSchemeSeed: _green),
    darkTheme: ThemeData(colorSchemeSeed: _green, brightness: Brightness.dark),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    routerConfig: ref.watch(routerProvider),
  );
}
