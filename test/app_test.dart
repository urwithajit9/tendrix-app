import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tendrix_app/app.dart';
import 'package:tendrix_app/auth/session.dart';

import 'fakes.dart';

void main() {
  late FakeCanopy fake;
  late MemoryStore store;

  setUp(() {
    fake = FakeCanopy(
      sites: [
        {'id': 's1', 'name': 'Balcony'},
      ],
    );
    store = MemoryStore();
  });

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [canopyProvider.overrideWithValue(fake.client(store))],
        child: const TendrixApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);
  Finder button(String label) => find.widgetWithText(FilledButton, label);

  Future<void> signIn(WidgetTester tester, String password) async {
    await tester.enterText(field('Email'), 'a@b.c');
    await tester.enterText(field('Password'), password);
    await tester.tap(button('Sign in'));
    await tester.pumpAndSettle();
  }

  testWidgets('sign in, see the sites, sign out', (tester) async {
    await start(tester);
    expect(find.text('Balcony'), findsNothing);
    await signIn(tester, 'correct horse');
    expect(find.text('Balcony'), findsOneWidget);

    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();
    expect(button('Sign in'), findsOneWidget);
    expect(store.token, isNull);
  });

  testWidgets('a wrong password says so and stays here', (tester) async {
    await start(tester);
    await signIn(tester, 'wrong');
    expect(find.text('The email or password is wrong.'), findsOneWidget);
    expect(button('Sign in'), findsOneWidget);
  });

  testWidgets('being offline does not read as a wrong password', (
    tester,
  ) async {
    await start(tester);
    fake.offline = true;
    await signIn(tester, 'correct horse');
    expect(find.textContaining('Cannot reach Tendrix'), findsOneWidget);
  });

  testWidgets('bad input never reaches Canopy', (tester) async {
    await start(tester);
    await tester.tap(button('Sign in'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter an email address'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(fake.calls, isEmpty);
  });

  testWidgets('register asks for the email to be confirmed', (tester) async {
    await start(tester);
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Email'), 'a@b.c');
    await tester.enterText(field('Password'), 'short');
    await tester.tap(button('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    expect(fake.calls, isEmpty);

    await tester.enterText(field('Password'), 'long enough');
    await tester.tap(button('Create account'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['POST /v1/auth/register']);
    expect(find.textContaining('Check your email'), findsOneWidget);
  });

  testWidgets('a reset does not say whether the account exists', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Email'), 'a@b.c');
    await tester.tap(button('Send the link'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['POST /v1/auth/password-reset']);
    expect(
      find.textContaining('If this address has an account'),
      findsOneWidget,
    );
  });

  testWidgets('a stored session opens the sites', (tester) async {
    store.token = fake.refresh = 'from-last-time';
    await start(tester);
    expect(find.text('Balcony'), findsOneWidget);
  });

  testWidgets('a session Canopy has ended returns to sign in', (tester) async {
    store.token = 'revoked-elsewhere';
    await start(tester);
    expect(button('Sign in'), findsOneWidget);
  });

  testWidgets('offline at start keeps the session and offers a retry', (
    tester,
  ) async {
    store.token = fake.refresh = 'from-last-time';
    fake.offline = true;
    await start(tester);
    expect(find.textContaining('Cannot reach Tendrix'), findsOneWidget);
    fake.offline = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Balcony'), findsOneWidget);
  });

  testWidgets('usable at 200 % text on a small phone (APP-023)', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final handle = tester.ensureSemantics();
    await start(tester);
    // An overflow would already have failed the test.
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });
}
