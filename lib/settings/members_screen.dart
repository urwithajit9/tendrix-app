import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/session.dart';
import '../l10n/app_localizations.dart';
import '../sites/site_data.dart';
import '../zones/texts.dart';

final membersProvider = FutureProvider.autoDispose.family<List<Member>, String>(
  (ref, site) => ref.watch(canopyProvider).members(site),
  retry: (_, _) => null,
);

/// Who may use a site, and until when (PRD-022).
class MembersScreen extends ConsumerStatefulWidget {
  const MembersScreen(this.siteId, {super.key});
  final String siteId;

  @override
  ConsumerState<MembersScreen> createState() => _MembersScreenState();
}

class _MembersScreenState extends ConsumerState<MembersScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  Role _role = Role.guest;
  DateTime? _until;
  bool _busy = false;
  String? _said;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function(Canopy) what, String done) async {
    final s = Strings.of(context);
    setState(() {
      _busy = true;
      _said = null;
    });
    String said;
    try {
      await what(ref.read(canopyProvider));
      said = done;
    } on CanopyException catch (e) {
      said = e.status == 409 ? s.memberLastOwner : siteErrorText(s, e);
    } on Exception catch (e) {
      said = siteErrorText(s, e);
    }
    if (!mounted) return;
    ref.invalidate(membersProvider(widget.siteId));
    setState(() {
      _busy = false;
      _said = said;
    });
  }

  Future<void> _remove(Member member) async {
    final s = Strings.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.memberRemoveAsk(member.email)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.remove),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _do(
      (c) => c.removeMember(widget.siteId, member.account),
      s.memberRemoved,
    );
  }

  Future<void> _pickDay() async {
    final now = ref.read(nowProvider)();
    final day = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day != null && mounted) setState(() => _until = day);
  }

  String _day(DateTime at) =>
      DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag())
          .format(at);

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    String name(Role role) => switch (role) {
      Role.owner => s.roleOwner,
      Role.member => s.roleMember,
      Role.guest => s.roleGuest,
    };
    return Scaffold(
      appBar: AppBar(title: Text(s.membersTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_said case final said?)
            Semantics(liveRegion: true, child: Text(said)),
          ...switch (ref.watch(membersProvider(widget.siteId))) {
            AsyncData(:final value) => [
              for (final m in value)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(m.email),
                  subtitle: Text(
                    [
                      name(m.role),
                      if (m.expiresAt case final at?)
                        s.memberUntil(
                          _day(DateTime.fromMillisecondsSinceEpoch(at * 1000)),
                        ),
                    ].join(', '),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.person_remove),
                    tooltip: s.memberRemove(m.email),
                    onPressed: _busy ? null : () => _remove(m),
                  ),
                ),
              const SizedBox(height: 16),
              _invite(s, name),
            ],
            // Canopy shows the addresses to owners only.
            AsyncError(error: CanopyException(status: 403)) => [
              Text(s.membersOwnerOnly),
            ],
            AsyncError(:final error) => [
              Text(siteErrorText(s, error)),
              TextButton(
                onPressed: () => ref.invalidate(membersProvider(widget.siteId)),
                child: Text(s.retry),
              ),
            ],
            _ => const [LinearProgressIndicator()],
          },
        ],
      ),
    );
  }

  Widget _invite(Strings s, String Function(Role) name) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(s.inviteTitle, style: Theme.of(context).textTheme.titleMedium),
        TextFormField(
          controller: _email,
          decoration: InputDecoration(labelText: s.email),
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          validator: (v) => (v ?? '').contains('@') ? null : s.emailInvalid,
        ),
        RadioGroup<Role>(
          groupValue: _role,
          onChanged: (role) => setState(() {
            _role = role ?? _role;
            if (_role != Role.guest) _until = null;
          }),
          child: Column(
            children: [
              for (final (role, help) in [
                (Role.guest, s.roleGuestHelp),
                (Role.member, s.roleMemberHelp),
                (Role.owner, s.roleOwnerHelp),
              ])
                RadioListTile(
                  value: role,
                  title: Text(name(role)),
                  subtitle: Text(help),
                ),
            ],
          ),
        ),
        if (_role == Role.guest)
          OutlinedButton(
            onPressed: _pickDay,
            child: Text(
              _until == null ? s.guestNoEnd : s.memberUntil(_day(_until!)),
            ),
          ),
        FilledButton(
          onPressed: _busy
              ? null
              : () {
                  if (!_form.currentState!.validate()) return;
                  final until = _until;
                  _do(
                    (c) => c.invite(
                      widget.siteId,
                      _email.text.trim(),
                      _role,
                      // To the end of the chosen day.
                      expiresAt: until == null
                          ? null
                          : DateTime(
                                  until.year,
                                  until.month,
                                  until.day + 1,
                                ).millisecondsSinceEpoch ~/
                                1000,
                    ),
                    s.inviteSent,
                  );
                },
          child: Text(s.invite),
        ),
      ],
    ),
  );
}
