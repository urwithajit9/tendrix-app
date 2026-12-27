import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tendrix_app/src/rust/api.dart';
import 'package:tendrix_app/src/rust/frb_generated.dart';

/// P4-T01: the cases shared with Rust and the Console's wasm give the same
/// results from Dart. Needs the library: `cd rust && cargo build --locked`.
void main() {
  final library = File(
    Platform.isMacOS
        ? 'rust/target/debug/libseed_flutter.dylib'
        : 'rust/target/debug/libseed_flutter.so',
  );
  // CI builds it, so there a missing library fails instead of being skipped.
  final skip = library.existsSync() || Platform.environment['CI'] != null
      ? null
      : 'run `cargo build --locked` in rust/ first';

  setUpAll(() async {
    if (skip != null) return;
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(library.absolute.path),
    );
  });

  final all = jsonDecode(
    File('rust/tests/fixtures.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  String request(Map<String, dynamic> c) => c['request'] is String
      ? c['request'] as String
      : jsonEncode(c['request']);

  List<int> bytes(String hex) => [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];

  final calls = <String, Future<Object?> Function(Map<String, dynamic>)>{
    'validate_zones': (c) async {
      await validateZones(request: request(c));
      return null;
    },
    'preview_rules': (c) async =>
        jsonDecode(await previewRules(request: request(c))),
    'decode_genome': (c) async => jsonDecode(
      await decodeGenome(
        kind: c['kind'] as String,
        bytes: bytes(c['hex'] as String),
      ),
    ),
  };

  test('every shared function is covered', () {
    expect(
      all.keys.where((k) => !k.startsWith('_')).toSet(),
      calls.keys.toSet(),
    );
  });

  for (final MapEntry(key: function, value: call) in calls.entries) {
    for (final c in (all[function] as List).cast<Map<String, dynamic>>()) {
      test('$function: ${c['name']}', skip: skip, () async {
        final expected = c['expect'] as Map<String, dynamic>;
        if (expected['err'] case final String start) {
          await expectLater(
            call(c),
            throwsA(isA<String>().having((e) => e, 'error', startsWith(start))),
          );
        } else {
          expect(await call(c), expected['ok']);
        }
      });
    }
  }
}
