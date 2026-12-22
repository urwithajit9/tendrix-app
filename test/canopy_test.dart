import 'package:flutter_test/flutter_test.dart';
import 'package:tendrix_app/api/canopy.dart';

import 'fakes.dart';

Matcher throwsStatus(int status) =>
    throwsA(isA<CanopyException>().having((e) => e.status, 'status', status));

void main() {
  late FakeCanopy fake;
  late MemoryStore store;
  late Canopy canopy;
  late int signedOut;

  setUp(() {
    fake = FakeCanopy(
      sites: [
        {'id': 's1', 'name': 'Balcony'},
      ],
    );
    store = MemoryStore();
    canopy = fake.client(store);
    signedOut = 0;
    canopy.onSignedOut = () => signedOut++;
  });

  test('signing in stores only the refresh token', () async {
    await canopy.login('a@b.c', 'correct horse');
    expect(store.token, 'refresh-1');
    expect((await canopy.sites()).single.name, 'Balcony');
  });

  test('a wrong password stores nothing', () async {
    await expectLater(canopy.login('a@b.c', 'no'), throwsStatus(401));
    expect(store.token, isNull);
    expect(signedOut, 0);
  });

  test('a restart continues the session from the stored token', () async {
    await canopy.login('a@b.c', 'correct horse');
    final restarted = fake.client(store);
    expect(await restarted.hasSession(), isTrue);
    expect(await restarted.sites(), hasLength(1));
    expect(store.token, 'refresh-2');
  });

  test('requests that expire together refresh once (CLD-011)', () async {
    await canopy.login('a@b.c', 'correct horse');
    fake.expireAccess();
    await Future.wait([canopy.sites(), canopy.sites(), canopy.sites()]);
    expect(fake.calls.where((c) => c.endsWith('/refresh')), hasLength(1));
    expect(signedOut, 0);
  });

  test('a refused refresh signs out', () async {
    store.token = 'stale';
    await expectLater(canopy.sites(), throwsStatus(401));
    expect(store.token, isNull);
    expect(signedOut, 1);
  });

  test('being offline does not sign out', () async {
    await canopy.login('a@b.c', 'correct horse');
    fake.expireAccess();
    fake.offline = true;
    await expectLater(canopy.sites(), throwsA(isA<OfflineException>()));
    expect(store.token, 'refresh-1');
    expect(signedOut, 0);
  });

  test('a fault at Canopy does not sign out', () async {
    store.token = 'kept';
    fake.failWith = 502;
    await expectLater(canopy.sites(), throwsStatus(502));
    expect(store.token, 'kept');
    expect(signedOut, 0);
  });

  test('signing out offline still forgets the token', () async {
    await canopy.login('a@b.c', 'correct horse');
    fake.offline = true;
    await canopy.logout();
    expect(store.token, isNull);
  });

  test('a refresh under way cannot undo a sign-out', () async {
    await canopy.login('a@b.c', 'correct horse');
    fake
      ..expireAccess()
      ..refreshDelay = const Duration(milliseconds: 50);
    final pending = expectLater(canopy.sites(), throwsStatus(401));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await canopy.logout();
    await pending;
    expect(store.token, isNull);
  });

  test('a release build refuses plain HTTP', () {
    expect(
      () => canopyBase('http://canopy.example', release: true),
      throwsArgumentError,
    );
    expect(canopyBase('https://canopy.example', release: true).scheme, 'https');
    expect(canopyBase('http://10.0.2.2:8080', release: false).port, 8080);
  });
}
