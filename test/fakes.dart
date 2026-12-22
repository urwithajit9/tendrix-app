import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tendrix_app/api/canopy.dart';

class MemoryStore implements TokenStore {
  MemoryStore([this.token]);
  String? token;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String? value) async => token = value;
}

/// Canopy as far as the app can tell: rotating refresh tokens that end the
/// session when one is used twice (CLD-011), and access tokens that expire.
class FakeCanopy {
  FakeCanopy({this.sites = const []});

  final List<Map<String, Object?>> sites;
  final List<String> calls = [];
  bool offline = false;
  int? failWith;
  int _n = 0;
  String access = 'none';
  String refresh = 'none';
  Duration refreshDelay = Duration.zero;

  Canopy client(TokenStore store) => Canopy(
    base: Uri.parse('http://canopy.test'),
    store: store,
    client: MockClient(_handle),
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
      case '/v1/sites':
        return r.headers['authorization'] == 'Bearer $access'
            ? _json(200, sites)
            : _json(401, {'title': 'Not signed in'});
    }
    return http.Response('', 404);
  }
}
