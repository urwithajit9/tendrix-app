import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../l10n/app_localizations.dart';
import 'session.dart';

String errorText(Strings s, Object error) => switch (error) {
  OfflineException() => s.errorOffline,
  CanopyException(status: 401) => s.errorCredentials,
  CanopyException(status: 429) => s.errorTooMany,
  _ => s.errorOther,
};

enum AuthForm { signIn, register, reset }

/// Sign in, create an account, or ask for a reset link (APP-001).
class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen(this.form, {super.key});
  final AuthForm form;

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _key = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  Object? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_key.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final email = _email.text.trim();
    final canopy = ref.read(canopyProvider);
    try {
      switch (widget.form) {
        case AuthForm.signIn:
          await ref
              .read(sessionProvider.notifier)
              .signIn(email, _password.text);
        case AuthForm.register:
          await canopy.register(email, _password.text);
          _sent = true;
        case AuthForm.reset:
          await canopy.requestPasswordReset(email);
          _sent = true;
      }
    } on Exception catch (e) {
      _error = e;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final form = widget.form;
    final action = switch (form) {
      AuthForm.signIn => s.signIn,
      AuthForm.register => s.createAccount,
      AuthForm.reset => s.resetSend,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(switch (form) {
          AuthForm.signIn => s.appName,
          AuthForm.register => s.createAccount,
          AuthForm.reset => s.resetTitle,
        }),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: _sent ? _done(s) : _fields(s, action),
            ),
          ),
        ),
      ),
    );
  }

  // The same words whether or not the address has an account (CLD-015).
  Widget _done(Strings s) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 16,
    children: [
      Semantics(
        liveRegion: true,
        child: Text(
          widget.form == AuthForm.register ? s.registerSent : s.resetSent,
        ),
      ),
      FilledButton(
        onPressed: () => context.go('/sign-in'),
        child: Text(s.backToSignIn),
      ),
    ],
  );

  Widget _fields(Strings s, String action) {
    final form = widget.form;
    final creating = form == AuthForm.register;
    return Form(
      key: _key,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            TextFormField(
              controller: _email,
              decoration: InputDecoration(labelText: s.email),
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              autocorrect: false,
              textInputAction: form == AuthForm.reset
                  ? TextInputAction.done
                  : TextInputAction.next,
              onFieldSubmitted: form == AuthForm.reset
                  ? (_) => _submit()
                  : null,
              validator: (v) => RegExp(r'^\S+@\S+$').hasMatch((v ?? '').trim())
                  ? null
                  : s.emailInvalid,
            ),
            if (form != AuthForm.reset)
              TextFormField(
                controller: _password,
                decoration: InputDecoration(
                  labelText: s.password,
                  helperText: creating ? s.passwordHelp : null,
                ),
                obscureText: true,
                autofillHints: [
                  creating ? AutofillHints.newPassword : AutofillHints.password,
                ],
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                validator: (v) => switch (v ?? '') {
                  '' => s.passwordMissing,
                  final p when creating && p.length < 8 => s.passwordShort,
                  _ => null,
                },
              ),
            if (_error case final error?)
              Semantics(
                liveRegion: true,
                child: Text(
                  errorText(s, error),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(action),
            ),
            if (form == AuthForm.signIn) ...[
              OutlinedButton(
                onPressed: () => context.go('/register'),
                child: Text(s.createAccount),
              ),
              TextButton(
                onPressed: () => context.go('/reset'),
                child: Text(s.forgotPassword),
              ),
            ] else
              TextButton(
                onPressed: () => context.go('/sign-in'),
                child: Text(creating ? s.haveAccount : s.backToSignIn),
              ),
          ],
        ),
      ),
    );
  }
}
