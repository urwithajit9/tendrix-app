// Canopy's REST API (spec 07 §7.4) for the app.
//
// shortcut: written by hand, because Canopy's OpenAPI document has no schemas
// for /v1/auth/*; generate it once canopy-api adds them (CLD-030).
import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;

import 'package:http/http.dart' as http;

import '../hub/hub.dart';
import 'models.dart';

export 'models.dart';

/// Where the refresh token is kept: the Keychain or Keystore in the app, memory
/// in tests.
abstract interface class TokenStore {
  Future<String?> read();
  Future<void> write(String? token);
}

/// Canopy answered with an error (RFC 9457).
class CanopyException implements Exception {
  const CanopyException(this.status, this.title);
  final int status;
  final String title;

  @override
  String toString() => 'CanopyException($status, $title)';
}

/// Canopy could not be reached.
class OfflineException implements Exception {
  const OfflineException();
}

/// The address to talk to. A release build refuses plain HTTP: it would send
/// the password in the clear.
Uri canopyBase(String url, {required bool release}) {
  final base = Uri.parse(url);
  if (release && base.scheme != 'https') {
    throw ArgumentError.value(url, 'CANOPY_URL', 'must be https in a release');
  }
  return base;
}

class Canopy {
  Canopy({
    required this.base,
    required this.store,
    required this.client,
    this.onSignedOut,
    this.askEvery = const Duration(seconds: 1),
    this.hubStore,
    this.hubClient = pinnedClient,
    this.hubPause = const Duration(seconds: 30),
  });

  final Uri base;
  final TokenStore store;
  final http.Client client;

  /// How often to ask what became of a command.
  final Duration askEvery;

  /// The hubs on the home network, which are asked first (APP-020).
  final HubStore? hubStore;
  final http.Client Function(String pin) hubClient;

  /// How long a hub that did not answer is left alone. The phone is probably
  /// away from home, and trying every time would slow every screen down.
  final Duration hubPause;
  final Map<String, (http.Client, DateTime?)> _hubs = {};

  /// Called when Canopy ends the session, not when the person signs out.
  void Function()? onSignedOut;

  String? _access;
  Future<void>? _refreshing;

  // Changes at every sign-in and sign-out, so a refresh that was under way
  // cannot bring back a session that has ended since.
  int _epoch = 0;

  Future<bool> hasSession() async => await store.read() != null;

  Future<void> register(String email, String password) =>
      _post('/v1/auth/register', {'email': email, 'password': password});

  Future<void> requestPasswordReset(String email) =>
      _post('/v1/auth/password-reset', {'email': email});

  Future<void> login(String email, String password) async {
    final response = await _post('/v1/auth/login', {
      'email': email,
      'password': password,
    });
    _epoch++;
    await _keep(response);
  }

  /// Signs this device out even when Canopy cannot be reached.
  Future<void> logout() async {
    final token = await store.read();
    _epoch++;
    _access = null;
    await store.write(null);
    // A hub's token opens valves without Canopy, so it goes with the account.
    await hubStore?.write(const []);
    if (token == null) return;
    try {
      await _post('/v1/auth/logout', {'refresh_token': token});
    } on OfflineException {
      // The token at Canopy expires by itself after 30 days.
    } on CanopyException {
      // Same.
    }
  }

  Future<List<Site>> sites() async {
    try {
      return await _getList('/v1/sites', Site.fromJson);
    } on OfflineException {
      final hubs = await hubStore?.read() ?? const [];
      if (hubs.isEmpty) rethrow;
      return [for (final h in hubs) Site(id: h.site, name: h.name)];
    }
  }

  /// A site with its zones, devices and safety state.
  Future<Site> site(String id) async {
    if (await _hub(id) case final hub?) {
      try {
        final seen = _object(await _atHub(hub, 'GET', '/sites/${hub.hubSite}'));
        return Site.fromJson({...seen, 'id': id});
      } on OfflineException {
        // Not at home. Canopy knows it too.
      } on CanopyException {
        // The token was revoked at the hub.
      }
    }
    return Site.fromJson(_object(await _authed('GET', _site(id))));
  }

  /// What each plant wants at this site, the owner's changes included.
  Future<List<Profile>> profiles(String site) async {
    try {
      return await _getList(_site(site, '/profiles'), Profile.fromJson);
    } on OfflineException {
      final hub = await _hub(site);
      if (hub == null) rethrow;
      // shortcut: the hub serves the plain Almanac, without the owner's
      // changes; give hub-api /sites/{id}/profiles when that matters.
      return _read(await _atHub(hub, 'GET', '/almanac'), Profile.fromJson);
    }
  }

  /// Owner only.
  Future<void> createZone(
    String site, {
    required int id,
    required String name,
    required String profileKey,
    required int valve,
  }) => _authed('POST', _site(site, '/zones'), {
    'id': id,
    'name': name,
    'profile_key': profileKey,
    'valve': valve,
  });

  /// Owner only.
  Future<List<Member>> members(String site) =>
      _getList(_site(site, '/members'), Member.fromJson);

  /// Owner only. Canopy does not say whether the address has an account.
  Future<void> invite(String site, String email, Role role, {int? expiresAt}) =>
      _authed('POST', _site(site, '/members'), {
        'email': email,
        'role': role.name,
        'expires_at': ?expiresAt,
      });

  /// Owner only. The last owner cannot be removed (409).
  Future<void> removeMember(String site, String account) =>
      _authed('DELETE', _site(site, '/members/$account'));

  /// Readings between two times: every one, or hourly means.
  Future<List<Point>> readings(
    String site,
    int sensor,
    ReadingKind kind, {
    required int from,
    required int to,
    required bool hourly,
  }) async {
    Map<String, String> query(String kind) => {
      'sensor': '$sensor',
      'kind': kind,
      'from': '$from',
      'to': '$to',
      'res': hourly ? 'hour' : 'raw',
    };
    try {
      return await _getList(
        _site(site, '/readings', query('${kind.canopy}')),
        Point.fromJson,
      );
    } on OfflineException {
      final hub = await _hub(site);
      if (hub == null) rethrow;
      final path = Uri(
        path: '/sites/${hub.hubSite}/readings',
        queryParameters: query(kind.hub),
      );
      return _read(await _atHub(hub, 'GET', '$path'), Point.fromJson);
    }
  }

  Future<List<SiteEvent>> events(
    String site, {
    required int from,
    required int to,
    String? kind,
  }) => _getList(
    _site(site, '/events', {'from': '$from', 'to': '$to', 'kind': ?kind}),
    SiteEvent.fromJson,
  );

  // Each of these asks the hub and returns what became of it (APP-021).

  Future<CommandResult> water(String site, int zone, Duration run) => _command(
    site,
    'POST',
    '/zones/$zone/water',
    {'duration_s': run.inSeconds},
  );

  Future<CommandResult> approve(String site, int zone) =>
      _command(site, 'POST', '/zones/$zone/approve');

  Future<CommandResult> setMode(String site, int zone, ZoneMode mode) =>
      _command(site, 'PUT', '/zones/$zone/mode', {'mode': mode.name});

  /// Stops all watering, until [until] or until somebody resumes (PRD-012).
  Future<CommandResult> hold(String site, {int? until}) =>
      _command(site, 'POST', '/hold', {'until': ?until});

  Future<CommandResult> resume(String site) =>
      _command(site, 'DELETE', '/hold');

  Future<CommandResult> setAway(String site, {required bool away}) =>
      _command(site, 'PUT', '/away', {'away': away});

  /// Only for a person who has ticked the whole checklist (SAF-021).
  Future<CommandResult> resetLockout(String site) =>
      _command(site, 'POST', '/safety/reset', {'checklist_confirmed': true});

  /// How many times to ask, a second apart. The hub answers in under five seconds when it is
  /// online (CLD-031), and says itself after ten that nothing carried it out.
  static const _patience = 20;

  /// Sends a command and waits for its real result. Still
  /// [CommandStatus.pending] when the hub has said nothing in that time.
  Future<CommandResult> _command(
    String site,
    String method,
    String rest, [
    Json? body,
  ]) async {
    if (await _answeringHub(site) case final hub?) {
      final http.Response sent;
      try {
        sent = await _atHub(hub, method, '/sites/${hub.hubSite}$rest', body);
      } on OfflineException {
        // It may have arrived. Asking Canopy as well could water twice.
        return const CommandResult(CommandStatus.pending);
      }
      final id = _object(sent)['command_id']! as String;
      return _outcome(() => _atHub(hub, 'GET', '/commands/$id'));
    }
    final sent = _object(await _authed(method, _site(site, rest), body));
    final result = '/v1/commands/${sent['command_id']! as String}';
    return _outcome(() => _authed('GET', result));
  }

  Future<CommandResult> _outcome(Future<http.Response> Function() ask) async {
    for (var i = 0; i < _patience; i++) {
      await Future<void>.delayed(askEvery);
      try {
        final now = CommandResult.fromJson(_object(await ask()));
        if (now.status != CommandStatus.pending) return now;
      } on OfflineException {
        // It was sent. Losing the connection now says nothing about the valve,
        // so this must not read as "not sent".
      }
    }
    return const CommandResult(CommandStatus.pending);
  }

  Future<HubLink?> _hub(String site) async {
    final hubs = await hubStore?.read() ?? const [];
    return hubs.where((h) => h.site == site).firstOrNull;
  }

  /// Checks a hub before it is kept: throws if it cannot be reached with this
  /// certificate, or refuses the token.
  Future<void> tryHub(HubLink hub) async {
    _hubs.remove(hub.pin)?.$1.close();
    await _atHub(hub, 'GET', '/sites/${hub.hubSite}');
  }

  /// The hub, if this phone can reach it and the hub still knows the phone.
  /// Settled before a command is sent, because afterwards it is too late to
  /// choose another way.
  Future<HubLink?> _answeringHub(String site) async {
    final hub = await _hub(site);
    if (hub == null) return null;
    try {
      await _atHub(hub, 'GET', '/sites/${hub.hubSite}');
      return hub;
    } on OfflineException {
      return null;
    } on CanopyException {
      return null;
    }
  }

  Future<http.Response> _atHub(
    HubLink hub,
    String method,
    String rest, [
    Json? body,
  ]) async {
    final (client, silentSince) = _hubs[hub.pin] ?? (hubClient(hub.pin), null);
    if (silentSince != null &&
        DateTime.now().difference(silentSince) < hubPause) {
      throw const OfflineException();
    }
    try {
      final response = await _exchange(
        client,
        method,
        hub.path(rest),
        body: body,
        token: hub.token,
        timeout: const Duration(seconds: 5),
      );
      _hubs[hub.pin] = (client, null);
      return response;
    } on OfflineException {
      _hubs[hub.pin] = (client, DateTime.now());
      rethrow;
    }
  }

  static String _site(
    String id, [
    String rest = '',
    Map<String, String>? query,
  ]) => Uri(
    path: '/v1/sites/${Uri.encodeComponent(id)}$rest',
    queryParameters: query,
  ).toString();

  static Json _object(http.Response response) =>
      jsonDecode(response.body) as Json;

  Future<List<T>> _getList<T>(String path, T Function(Json) read) async =>
      _read(await _authed('GET', path), read);

  static List<T> _read<T>(http.Response response, T Function(Json) read) => [
    for (final item in jsonDecode(response.body) as List<Object?>)
      read(item! as Json),
  ];

  Future<http.Response> _authed(
    String method,
    String path, [
    Json? body,
  ]) async {
    if (_access == null) await _refresh();
    final used = _access;
    try {
      return await _send(method, path, body: body, token: used);
    } on CanopyException catch (e) {
      if (e.status != 401) rethrow;
      // Another request may already have renewed it.
      if (_access == used) await _refresh();
      return _send(method, path, body: body, token: _access);
    }
  }

  // One refresh at a time: Canopy treats a refresh token it sees twice as
  // stolen and ends the whole session (CLD-011).
  Future<void> _refresh() =>
      _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<void> _doRefresh() async {
    final epoch = _epoch;
    final token = await store.read();
    if (token == null) throw const CanopyException(401, 'Signed out');
    final http.Response response;
    try {
      response = await _post('/v1/auth/refresh', {'refresh_token': token});
    } on CanopyException catch (e) {
      // Only a refusal ends the session. Being offline or a fault at Canopy
      // must not sign anybody out.
      if (e.status == 401 && epoch == _epoch) {
        _epoch++;
        _access = null;
        await store.write(null);
        onSignedOut?.call();
      }
      rethrow;
    }
    if (epoch != _epoch) throw const CanopyException(401, 'Signed out');
    await _keep(response);
  }

  Future<void> _keep(http.Response response) async {
    final session = _object(response);
    _access = session['access_token']! as String;
    await store.write(session['refresh_token']! as String);
  }

  Future<http.Response> _post(String path, Json body) =>
      _send('POST', path, body: body);

  Future<http.Response> _send(
    String method,
    String path, {
    Json? body,
    String? token,
  }) => _exchange(client, method, base.resolve(path), body: body, token: token);

  static Future<http.Response> _exchange(
    http.Client client,
    String method,
    Uri uri, {
    Json? body,
    String? token,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final request = http.Request(method, uri);
    request.headers['accept'] = 'application/json';
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on http.ClientException {
      throw const OfflineException();
    } on IOException {
      // The hub's certificate is not the one that was paired, or a socket
      // failed below the client.
      throw const OfflineException();
    } on TimeoutException {
      throw const OfflineException();
    }
    if (response.statusCode >= 400) {
      throw CanopyException(response.statusCode, _title(response));
    }
    return response;
  }

  static String _title(http.Response response) {
    try {
      final problem = jsonDecode(response.body);
      if (problem case {'title': final String title}) return title;
    } on FormatException {
      // A proxy's error page, not Canopy's.
    }
    return 'HTTP ${response.statusCode}';
  }
}
