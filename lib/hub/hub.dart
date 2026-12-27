// The hub's own API on the home network (APP-020, HUB-060…063): the same
// shapes as Canopy's, so only the way there differs.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// A hub that this phone was paired with.
class HubLink {
  const HubLink({
    required this.site,
    required this.name,
    required this.hubSite,
    required this.address,
    required this.token,
    required this.pin,
  });

  factory HubLink.fromJson(Map<String, Object?> json) => HubLink(
    site: json['site']! as String,
    name: json['name']! as String,
    hubSite: json['hub_site']! as String,
    address: json['address']! as String,
    token: json['token']! as String,
    pin: json['pin']! as String,
  );

  /// The site's id at Canopy.
  final String site;
  final String name;

  /// The same site's id at the hub, which has its own.
  final String hubSite;

  /// `host` or `host:port`.
  final String address;

  /// From `trowel pair` on the hub.
  final String token;

  /// [fingerprint] of the only certificate accepted from this hub.
  final String pin;

  Map<String, Object?> toJson() => {
    'site': site,
    'name': name,
    'hub_site': hubSite,
    'address': address,
    'token': token,
    'pin': pin,
  };

  Uri path(String rest) => hubUri(address, rest);
}

/// Where the paired hubs are kept, tokens included.
abstract interface class HubStore {
  Future<List<HubLink>> read();
  Future<void> write(List<HubLink> hubs);
}

const _defaultPort = 8443;

Uri hubUri(String address, String rest) {
  final base = Uri.parse('https://$address');
  return base
      .replace(port: base.hasPort ? base.port : _defaultPort)
      .resolve('/local/v1$rest');
}

/// SHA-256 as `AB:CD:…`, the way `trowel pair` prints it on the hub.
String fingerprint(List<int> der) => [
  for (final b in sha256.convert(der).bytes)
    b.toRadixString(16).padLeft(2, '0').toUpperCase(),
].join(':');

/// Talks only to the hub with this certificate. The certificate is
/// self-signed, so the pin is all that tells the hub from an impostor; no
/// public authority is trusted here, or a certificate from one would pass
/// without being compared.
http.Client pinnedClient(String pin) => IOClient(
  HttpClient(context: SecurityContext(withTrustedRoots: false))
    ..connectionTimeout = const Duration(seconds: 2)
    ..badCertificateCallback = (cert, _, _) => fingerprint(cert.der) == pin,
);

/// What a hub shows before it is trusted.
typedef HubIdentity = ({String hubSite, String pin});

/// Reads the certificate at [address] and sends nothing.
Future<HubIdentity?> lookAtHub(String address) async {
  final uri = hubUri(address, '/');
  X509Certificate? seen;
  final socket = await SecureSocket.connect(
    uri.host,
    uri.port,
    context: SecurityContext(withTrustedRoots: false),
    timeout: const Duration(seconds: 5),
    onBadCertificate: (cert) {
      seen = cert;
      return true;
    },
  );
  socket.destroy();
  final cert = seen;
  // hub-api names its certificate after the site.
  final name = RegExp('CN=Tendrix hub ([A-Za-z0-9_-]+)')
      .firstMatch(cert?.subject ?? '')
      ?.group(1);
  return cert == null || name == null
      ? null
      : (hubSite: name, pin: fingerprint(cert.der));
}

String encodeHubs(List<HubLink> hubs) =>
    jsonEncode([for (final h in hubs) h.toJson()]);

List<HubLink> decodeHubs(String? raw) => raw == null
    ? const []
    : [
        for (final h in jsonDecode(raw) as List<Object?>)
          HubLink.fromJson(h! as Map<String, Object?>),
      ];
