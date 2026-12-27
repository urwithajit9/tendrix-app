import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/session.dart';
import '../hub/hub.dart';
import '../l10n/app_localizations.dart';
import '../sites/site_data.dart';

/// Reads a hub's certificate; replaced in tests.
final lookAtHubProvider = Provider((_) => lookAtHub);

/// Lets this phone talk to the hub directly at home (APP-020).
///
/// shortcut: the address is typed in. Finding the hub by itself needs mDNS
/// (`_tendrix._tcp`), which has to be tried on a real phone.
class HubScreen extends ConsumerStatefulWidget {
  const HubScreen(this.siteId, {super.key});
  final String siteId;

  @override
  ConsumerState<HubScreen> createState() => _HubScreenState();
}

class _HubScreenState extends ConsumerState<HubScreen> {
  final _address = TextEditingController();
  final _token = TextEditingController();
  List<HubLink> _links = const [];
  HubIdentity? _found;
  bool _busy = false;
  String? _said;

  HubStore? get _store => ref.read(canopyProvider).hubStore;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final links = await _store?.read() ?? const [];
    if (mounted) setState(() => _links = links);
  }

  @override
  void dispose() {
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    final s = Strings.of(context);
    setState(() {
      _busy = true;
      _said = null;
    });
    HubIdentity? found;
    try {
      found = await ref.read(lookAtHubProvider)(_address.text.trim());
    } on Exception {
      // Said below: nothing there, or not a hub.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _found = found;
      _said = found == null ? s.hubNotFound : null;
    });
  }

  Future<void> _save(List<HubLink> links) async {
    await _store?.write(links);
    if (!mounted) return;
    ref.invalidate(siteProvider(widget.siteId));
    setState(() => _links = links);
  }

  Future<void> _connect(HubIdentity found, String name) async {
    final s = Strings.of(context);
    final link = HubLink(
      site: widget.siteId,
      name: name,
      hubSite: found.hubSite,
      address: _address.text.trim(),
      token: _token.text.trim(),
      pin: found.pin,
    );
    setState(() => _busy = true);
    String? problem;
    try {
      await ref.read(canopyProvider).tryHub(link);
    } on CanopyException catch (e) {
      problem = e.status == 401 ? s.hubTokenWrong : s.errorOther;
    } on OfflineException {
      problem = s.hubNotFound;
    }
    if (problem == null) await _save([..._others, link]);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _found = problem == null ? null : _found;
      _said = problem ?? s.hubConnected;
    });
  }

  List<HubLink> get _others => [
    for (final h in _links)
      if (h.site != widget.siteId) h,
  ];

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final site = ref.watch(siteProvider(widget.siteId)).value;
    final link = _links.where((h) => h.site == widget.siteId).firstOrNull;
    final found = _found;
    return Scaffold(
      appBar: AppBar(title: Text(s.hubTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (_said case final said?)
                Semantics(liveRegion: true, child: Text(said)),
              if (link != null) ...[
                Text(s.hubPaired(link.address)),
                OutlinedButton(
                  onPressed: () => _save(_others),
                  child: Text(s.hubForget),
                ),
              ] else ...[
                Text(s.hubSteps),
                TextField(
                  controller: _address,
                  decoration: InputDecoration(
                    labelText: s.hubAddress,
                    helperText: s.hubAddressHelp,
                    helperMaxLines: 3,
                  ),
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  onChanged: (_) => setState(() => _found = null),
                ),
                TextField(
                  controller: _token,
                  decoration: InputDecoration(labelText: s.hubToken),
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => setState(() {}),
                ),
                if (found == null)
                  FilledButton(
                    onPressed:
                        _busy || _address.text.isEmpty || _token.text.isEmpty
                        ? null
                        : _look,
                    child: Text(s.hubLook),
                  )
                else ...[
                  Text(s.hubCompare),
                  SelectableText(
                    found.pin,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _connect(found, site?.name ?? found.hubSite),
                    child: Text(s.hubSame),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _found = null),
                    child: Text(s.cancel),
                  ),
                ],
              ],
            ],
          ),
        ],
      ),
    );
  }
}
