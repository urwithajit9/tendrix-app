// Canopy's REST API (spec 07 §7.4) for the app.
//
// shortcut: written by hand, because Canopy's OpenAPI document has no schemas
// for /v1/auth/*; generate it once canopy-api adds them (CLD-030).
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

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
  });

  final Uri base;
  final TokenStore store;
  final http.Client client;

  /// How often to ask what became of a command.
  final Duration askEvery;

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
    if (token == null) return;
    try {
      await _post('/v1/auth/logout', {'refresh_token': token});
    } on OfflineException {
      // The token at Canopy expires by itself after 30 days.
    } on CanopyException {
      // Same.
    }
  }

  Future<List<Site>> sites() => _getList('/v1/sites', Site.fromJson);

  /// A site with its zones, devices and safety state.
  Future<Site> site(String id) async =>
      Site.fromJson(_object(await _authed('GET', _site(id))));

  Future<List<Profile>> almanac() => _getList('/v1/almanac', Profile.fromJson);

  /// Moisture between two times: every reading, or hourly means.
  Future<List<Point>> moisture(
    String site,
    int sensor, {
    required int from,
    required int to,
    required bool hourly,
  }) => _getList(
    _site(site, '/readings', {
      'sensor': '$sensor',
      'kind': '1', // moisture, in Canopy's reading_kind table
      'from': '$from',
      'to': '$to',
      'res': hourly ? 'hour' : 'raw',
    }),
    Point.fromJson,
  );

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
    'POST',
    _site(site, '/zones/$zone/water'),
    {'duration_s': run.inSeconds},
  );

  Future<CommandResult> approve(String site, int zone) =>
      _command('POST', _site(site, '/zones/$zone/approve'));

  Future<CommandResult> setMode(String site, int zone, ZoneMode mode) =>
      _command('PUT', _site(site, '/zones/$zone/mode'), {'mode': mode.name});

  /// How many times to ask, a second apart. The hub answers in under five seconds when it is
  /// online (CLD-031), and says itself after ten that nothing carried it out.
  static const _patience = 20;

  /// Sends a command and waits for its real result. Still
  /// [CommandStatus.pending] when the hub has said nothing in that time.
  Future<CommandResult> _command(
    String method,
    String path, [
    Json? body,
  ]) async {
    final sent = _object(await _authed(method, path, body));
    final result = '/v1/commands/${sent['command_id']! as String}';
    for (var i = 0; i < _patience; i++) {
      await Future<void>.delayed(askEvery);
      try {
        final now = CommandResult.fromJson(
          _object(await _authed('GET', result)),
        );
        if (now.status != CommandStatus.pending) return now;
      } on OfflineException {
        // It was sent. Losing the connection now says nothing about the valve,
        // so this must not read as "not sent".
      }
    }
    return const CommandResult(CommandStatus.pending);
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

  Future<List<T>> _getList<T>(String path, T Function(Json) read) async {
    final body = jsonDecode((await _authed('GET', path)).body) as List<Object?>;
    return [for (final item in body) read(item! as Json)];
  }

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
  }) async {
    final request = http.Request(method, base.resolve(path));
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
          .timeout(const Duration(seconds: 15));
    } on http.ClientException {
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
