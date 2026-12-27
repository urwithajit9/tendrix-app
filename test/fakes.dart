import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tendrix_app/api/canopy.dart';
import 'package:tendrix_app/hub/hub.dart';

class MemoryStore implements TokenStore {
  MemoryStore([this.token]);
  String? token;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String? value) async => token = value;
}

class MemoryHubs implements HubStore {
  MemoryHubs([this.hubs = const []]);
  List<HubLink> hubs;

  @override
  Future<List<HubLink>> read() async => hubs;

  @override
  Future<void> write(List<HubLink> value) async => hubs = value;
}

const hubLink = HubLink(
  site: 's1',
  name: 'Balcony',
  hubSite: 'home',
  address: 'hub.test',
  token: 'hub-token',
  pin: 'AB:CD',
);

/// A hub's local API. It knows the site by its own id (HUB-062).
class FakeHub {
  final List<String> calls = [];
  bool away = false;

  /// Takes a command and is gone before it can answer.
  bool dropsCommands = false;
  Map<String, Object?> site = {...siteJson(), 'id': 'home', 'name': 'home'};

  http.Client client(String pin) => MockClient((r) async {
    calls.add('${r.method} ${r.url}');
    if (away) throw http.ClientException('no route');
    if (r.headers['authorization'] != 'Bearer hub-token') {
      return http.Response('{}', 401);
    }
    if (r.method != 'GET') {
      if (dropsCommands) throw http.ClientException('reset');
      return http.Response('{"command_id":"h1"}', 202);
    }
    return switch (r.url.path) {
      '/local/v1/sites/home' => http.Response(jsonEncode(site), 200),
      '/local/v1/commands/h1' => http.Response('{"status":"done"}', 200),
      '/local/v1/sites/home/readings' => http.Response(
        '[{"at":1,"value":42}]',
        200,
      ),
      _ => http.Response('{}', 404),
    };
  });
}

/// Canopy as far as the app can tell: rotating refresh tokens that end the
/// session when one is used twice (CLD-011), and access tokens that expire.
class FakeCanopy {
  FakeCanopy({this.sites = const []});

  final List<Map<String, Object?>> sites;

  /// What a command turns into, one answer per time it is asked for.
  List<Map<String, Object?>> results = [];
  List<Map<String, Object?>> points = [];
  List<Map<String, Object?>> events = [];
  Map<String, Object?>? lastBody;
  Uri? lastReadings;
  final List<String> calls = [];
  bool offline = false;
  int? failWith;
  int _n = 0;
  String access = 'none';
  String refresh = 'none';
  Duration refreshDelay = Duration.zero;

  /// The people of a site; null refuses, as Canopy does to who is no owner.
  List<Map<String, Object?>>? members = [];

  Canopy client(TokenStore store, {HubStore? hubs, FakeHub? hub}) => Canopy(
    base: Uri.parse('http://canopy.test'),
    store: store,
    client: MockClient(_handle),
    askEvery: const Duration(milliseconds: 1),
    hubStore: hubs,
    hubClient: (hub ?? FakeHub()).client,
  );

  void expireAccess() => access = 'expired-at-canopy';

  Map<String, Object?> _session() {
    _n++;
    access = 'access-$_n';
    refresh = 'refresh-$_n';
    return {
      'access_token': access,
      'expires_in': 900,
      'refresh_token': refresh,
      'token_type': 'Bearer',
      'email_verified': true,
    };
  }

  static http.Response _json(int status, Object body) =>
      http.Response(jsonEncode(body), status);

  Future<http.Response> _handle(http.Request r) async {
    calls.add('${r.method} ${r.url.path}');
    if (offline) throw http.ClientException('no route');
    if (failWith case final status?) return http.Response('<html>', status);
    final body = r.body.isEmpty ? const {} : jsonDecode(r.body) as Map;
    switch (r.url.path) {
      case '/v1/auth/login':
        return body['password'] == 'correct horse'
            ? _json(200, _session())
            : _json(401, {'title': 'Not signed in'});
      case '/v1/auth/refresh':
        final http.Response answer;
        if (body['refresh_token'] == refresh) {
          answer = _json(200, _session());
        } else {
          access = refresh = 'revoked';
          answer = _json(401, {'title': 'Not signed in'});
        }
        // Canopy has decided; the answer is on its way.
        await Future<void>.delayed(refreshDelay);
        return answer;
      case '/v1/auth/register' || '/v1/auth/password-reset':
        return http.Response('', 202);
      case '/v1/auth/logout':
        access = refresh = 'revoked';
        return http.Response('', 204);
    }
    if (r.headers['authorization'] != 'Bearer $access') {
      return _json(401, {'title': 'Not signed in'});
    }
    return _signedIn(r, body);
  }

  http.Response _signedIn(http.Request r, Map<Object?, Object?> body) {
    final path = r.url.pathSegments.skip(1).toList();
    switch ((r.method, path)) {
      case ('GET', ['sites']):
        return _json(200, sites);
      case ('GET', ['sites', final id]):
        final site = sites.where((s) => s['id'] == id).firstOrNull;
        return site == null ? _json(404, {}) : _json(200, site);
      case ('GET', ['sites', _, 'profiles']):
        return _json(200, [
          {
            'key': 'basil',
            'name': 'Basil',
            'moisture_low': 40.0,
            'moisture_high': 70.0,
          },
          {
            'key': 'mint',
            'name': 'Mint',
            'moisture_low': 50.0,
            'moisture_high': 80.0,
          },
        ]);
      case ('GET', ['sites', _, 'readings']):
        lastReadings = r.url;
        return _json(200, points);
      case ('GET', ['sites', _, 'events']):
        return _json(200, events);
      case (_, ['sites', _, 'members', ...]):
        if (members == null) return _json(403, {});
        if (r.method == 'GET') return _json(200, members!);
        if (r.method == 'POST') lastBody = body.cast();
        if (r.method == 'DELETE' && members!.length == 1) return _json(409, {});
        return http.Response('', 204);
      case ('POST', ['sites', _, 'zones']):
        lastBody = body.cast();
        return _json(201, {});
      case ('GET', ['commands', 'c1']):
        return _json(
          200,
          results.length > 1 ? results.removeAt(0) : results[0],
        );
      case ('POST' || 'PUT' || 'DELETE', ['sites', _, ...]):
        lastBody = body.cast();
        return _json(202, {'command_id': 'c1', 'at': 0});
    }
    return http.Response('', 404);
  }
}

Map<String, Object?> zoneJson({
  int id = 1,
  String name = 'Basil pot',
  String mode = 'ask',
  double? pct = 50,
  bool stale = false,
  Map<String, Object?> state = const {},
  Map<String, Object?> more = const {},
}) => {
  'id': id,
  'name': name,
  'profile_key': 'basil',
  'valve': id,
  'mode': mode,
  'fallback': true,
  'sensor_ids': [id],
  'state': {
    'moisture_pct': pct,
    'moisture_at': 1000,
    'moisture_stale': stale,
    'watering_now': false,
    'in_cycle': false,
    'approved': false,
    'watered_today_s': 120,
    'last_watering_end': null,
    ...state,
  },
  ...more,
};

Map<String, Object?> siteJson({
  List<Map<String, Object?>> zones = const [],
  Map<String, Object?> safety = const {},
  Map<String, Object?> more = const {},
}) => {
  'id': 's1',
  'name': 'Balcony',
  'hold_until': null,
  'away': false,
  'zones': zones,
  'devices': <Object?>[],
  'safety': {
    'locked_out': null,
    'faulted_valves': <int>[],
    'at': 1000,
    ...safety,
  },
  ...more,
};

Map<String, Object?> eventJson(int at, String kind, Object? body) => {
  'at': at,
  'kind': kind,
  'body_b64': base64.encode(utf8.encode(jsonEncode(body))),
};
