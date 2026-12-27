import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/session.dart';
import '../l10n/app_localizations.dart';
import '../sites/ask.dart';
import '../sites/site_data.dart';
import '../sites/site_screen.dart';
import 'texts.dart';
import 'zone_screen.dart';

const _testRun = Duration(seconds: 30);

/// Below this nothing is flowing, as in `trowel flow-test`.
const _someLpm = 0.1;

/// The numbers offered. A Garden has six outputs on a Stem.
const _sensors = 32;
const _valves = 16;

enum FlowSeen { yes, no, noMeter }

/// Adds a zone: the plant, its sensor, its valve, a test run, and who decides
/// (APP-005).
class ZoneWizard extends ConsumerStatefulWidget {
  const ZoneWizard(this.siteId, {super.key});
  final String siteId;

  @override
  ConsumerState<ZoneWizard> createState() => _ZoneWizardState();
}

class _ZoneWizardState extends ConsumerState<ZoneWizard>
    with AsksHub<ZoneWizard> {
  final _name = TextEditingController();
  Profile? _plant;
  int? _sensor;
  int? _valve;

  /// The zone once Canopy has it; the hub reads sensor N for zone N.
  int? _made;
  bool _creating = false;
  String? _problem;
  FlowSeen? _flow;
  ZoneMode _mode = ZoneMode.ask;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickPlant(List<Profile> plants) async {
    final plant = await Navigator.push(
      context,
      MaterialPageRoute<Profile>(builder: (_) => PlantSearch(plants)),
    );
    if (plant == null || !mounted) return;
    setState(() {
      if (_name.text.isEmpty || _name.text == _plant?.name) {
        _name.text = plant.name;
      }
      _plant = plant;
    });
  }

  Future<void> _create() async {
    final s = Strings.of(context);
    setState(() {
      _creating = true;
      _problem = null;
    });
    String? problem;
    try {
      await ref
          .read(canopyProvider)
          .createZone(
            widget.siteId,
            id: _sensor!,
            name: _name.text.trim(),
            profileKey: _plant!.key,
            valve: _valve!,
          );
    } on Exception catch (e) {
      problem = siteErrorText(s, e);
    }
    if (!mounted) return;
    ref.invalidate(siteProvider(widget.siteId));
    setState(() {
      _creating = false;
      _problem = problem;
      if (problem == null) _made = _sensor;
    });
  }

  Future<void> _test(int zone) async {
    final s = Strings.of(context);
    final canopy = ref.read(canopyProvider);
    final now = ref.read(nowProvider);
    final from = now().millisecondsSinceEpoch ~/ 1000;
    setState(() => _flow = null);
    final ran = await ask(
      widget.siteId,
      (c) => c.water(widget.siteId, zone, _testRun),
      s.wizardTesting,
    );
    if (!ran || !mounted) return;
    setState(() => busy = true);
    // The hub sends readings on in batches, so they come some time after.
    var seen = FlowSeen.noMeter;
    for (var i = 0; i < 9 && seen != FlowSeen.yes; i++) {
      await Future<void>.delayed(canopy.askEvery * 10);
      if (!mounted) return;
      try {
        final flow = await canopy.readings(
          widget.siteId,
          hubSensor,
          ReadingKind.flow,
          from: from,
          to: now().millisecondsSinceEpoch ~/ 1000 + 120,
          hourly: false,
        );
        if (flow.any((p) => p.value > _someLpm)) {
          seen = FlowSeen.yes;
        } else if (flow.isNotEmpty) {
          seen = FlowSeen.no;
        }
      } on Exception {
        // Asked again; without an answer the person looks for themselves.
      }
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      _flow = seen;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final id = widget.siteId;
    final profiles = ref.watch(profilesProvider(id));
    return Scaffold(
      appBar: AppBar(title: Text(s.wizardTitle)),
      body: SiteBody(
        loaded: ref.watch(siteProvider(id)),
        onRetry: () => ref.invalidate(siteProvider(id)),
        builder: (site) => [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: switch (_made) {
              null => _choose(s, site, profiles),
              final zone => _tryOut(s, site, zone),
            },
          ),
        ],
      ),
    );
  }

  List<Widget> _choose(
    Strings s,
    Site site,
    AsyncValue<Map<String, Profile>> profiles,
  ) {
    final ready =
        _plant != null &&
        _sensor != null &&
        _valve != null &&
        _name.text.trim().isNotEmpty;
    return [
      if (_problem case final problem?)
        Semantics(liveRegion: true, child: Text(problem)),
      if (profiles.hasError && !profiles.hasValue) ...[
        Text(siteErrorText(s, profiles.error!)),
        TextButton(
          onPressed: () => ref.invalidate(profilesProvider(site.id)),
          child: Text(s.retry),
        ),
      ],
      OutlinedButton.icon(
        icon: const Icon(Icons.search),
        onPressed: switch (profiles.value) {
          null => null,
          final all => () => _pickPlant(all.values.toList()),
        },
        label: Text(_plant?.name ?? s.wizardPlant),
      ),
      TextField(
        controller: _name,
        decoration: InputDecoration(labelText: s.wizardName),
        onChanged: (_) => setState(() {}),
      ),
      _number(s.wizardSensor, s.wizardSensorHelp, _sensors, {
        for (final z in site.zones) ...{z.id, ...z.sensorIds},
      }, (n) => _sensor = n),
      _number(s.wizardValve, s.wizardValveHelp, _valves, {
        for (final z in site.zones) z.valve,
      }, (n) => _valve = n),
      FilledButton(
        onPressed: ready && !_creating ? _create : null,
        child: Text(s.wizardCreate),
      ),
    ];
  }

  Widget _number(
    String label,
    String help,
    int count,
    Set<int> taken,
    void Function(int?) set,
  ) => DropdownButtonFormField<int>(
    decoration: InputDecoration(
      labelText: label,
      helperText: help,
      helperMaxLines: 5,
    ),
    isExpanded: true,
    items: [
      for (var n = 1; n <= count; n++)
        if (!taken.contains(n)) DropdownMenuItem(value: n, child: Text('$n')),
    ],
    onChanged: (n) => setState(() => set(n)),
  );

  List<Widget> _tryOut(Strings s, Site site, int zone) => [
    Text(s.wizardCreated),
    Text(s.wizardTestHelp),
    answer,
    if (_flow case final flow?)
      Semantics(
        liveRegion: true,
        child: Text(switch (flow) {
          FlowSeen.yes => s.wizardFlow,
          FlowSeen.no => s.wizardNoFlow,
          FlowSeen.noMeter => s.wizardNoMeter,
        }),
      ),
    FilledButton.tonal(
      onPressed: busy ? null : () => _test(zone),
      child: Text(s.wizardTest),
    ),
    Text(s.modeTitle, style: Theme.of(context).textTheme.titleMedium),
    ModeChoice(
      value: _mode,
      onChanged: busy ? null : (mode) => setState(() => _mode = mode),
    ),
    FilledButton(
      onPressed: busy
          ? null
          : () async {
              final router = GoRouter.of(context);
              final ok = await ask(
                site.id,
                (c) => c.setMode(site.id, zone, _mode),
                s.resultMode,
              );
              if (ok) router.go('/sites/${site.id}/zones/$zone');
            },
      child: Text(s.wizardDone),
    ),
  ];
}

/// The plants that can be picked, by name.
class PlantSearch extends StatefulWidget {
  const PlantSearch(this.plants, {super.key});
  final List<Profile> plants;

  @override
  State<PlantSearch> createState() => _PlantSearchState();
}

class _PlantSearchState extends State<PlantSearch> {
  String _typed = '';

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final typed = _typed.trim().toLowerCase();
    final found = [
      for (final p in widget.plants)
        if (p.name.toLowerCase().contains(typed)) p,
    ]..sort((a, b) => a.name.compareTo(b.name));
    return Scaffold(
      appBar: AppBar(title: Text(s.wizardPlant)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            autofocus: true,
            decoration: InputDecoration(
              labelText: s.plantSearch,
              prefixIcon: const Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _typed = v),
          ),
          if (found.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(s.plantNone),
            ),
          for (final p in found)
            ListTile(
              title: Text(p.name),
              subtitle: Text(s.chartTarget(p.low.round(), p.high.round())),
              onTap: () => Navigator.pop(context, p),
            ),
        ],
      ),
    );
  }
}
