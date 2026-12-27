import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/session.dart';
import '../l10n/app_localizations.dart';
import '../sites/site_data.dart';
import '../sites/site_screen.dart';
import 'history_chart.dart';
import 'texts.dart';
import 'zone_status.dart';

/// One zone: its history and its controls (APP-007).
class ZoneScreen extends ConsumerWidget {
  const ZoneScreen(this.siteId, this.zoneId, {super.key});
  final String siteId;
  final int zoneId;

  static Zone? _find(Site? site, int id) =>
      site?.zones.where((z) => z.id == id).firstOrNull;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final loaded = ref.watch(siteProvider(siteId));
    final profiles = ref.watch(almanacProvider).value ?? const {};
    final now = ref.watch(nowProvider)();
    return Scaffold(
      appBar: AppBar(title: Text(_find(loaded.value, zoneId)?.name ?? '')),
      body: SiteBody(
        loaded: loaded,
        onRetry: () => ref.invalidate(siteProvider(siteId)),
        builder: (site) {
          final zone = _find(site, zoneId);
          // Removed by somebody else while this was open.
          if (zone == null) return [ListTile(title: Text(s.rejectUnknownZone))];
          final profile = profiles[zone.profileKey];
          return [
            SiteBanners(site),
            ZoneSummary(site: site, zone: zone, profile: profile),
            const SizedBox(height: 8),
            Text(switch (zone.state.lastWateringEnd) {
              null => s.neverWatered,
              final at => s.lastWatered(whenText(context, at, now)),
            }),
            Text(s.wateredToday((zone.state.wateredTodayS / 60).round())),
            const SizedBox(height: 16),
            HistoryChart(site: siteId, zone: zone, profile: profile),
            const SizedBox(height: 16),
            ZoneControls(
              site: site,
              zone: zone,
              status: zoneStatus(zone, site.safety, profile),
            ),
          ];
        },
      ),
    );
  }
}

class ZoneControls extends ConsumerStatefulWidget {
  const ZoneControls({
    required this.site,
    required this.zone,
    required this.status,
    super.key,
  });
  final Site site;
  final Zone zone;
  final ZoneStatus status;

  @override
  ConsumerState<ZoneControls> createState() => _ZoneControlsState();
}

class _ZoneControlsState extends ConsumerState<ZoneControls> {
  double _minutes = 5;
  bool _busy = false;
  String? _said;

  /// Asks the hub and shows what it really did, never a guess (APP-021).
  Future<void> _ask(
    Future<CommandResult> Function(Canopy, String site, int zone) ask,
    String done,
  ) async {
    final s = Strings.of(context);
    setState(() {
      _busy = true;
      _said = s.asking;
    });
    String said;
    try {
      final canopy = ref.read(canopyProvider);
      said = resultText(
        s,
        await ask(canopy, widget.site.id, widget.zone.id),
        done,
      );
    } on Exception catch (e) {
      said = siteErrorText(s, e);
    }
    if (!mounted) return;
    ref.invalidate(siteProvider(widget.site.id));
    setState(() {
      _busy = false;
      _said = said;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final zone = widget.zone;
    final minutes = _minutes.round();
    final needsOk =
        nextAction(widget.site, zone, widget.status) == NextAction.needsOk;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        // Above the buttons, so that it is seen without scrolling to it.
        if (_said case final said?)
          Semantics(liveRegion: true, child: Text(said)),
        if (needsOk)
          FilledButton(
            onPressed: _busy
                ? null
                : () => _ask((c, s, z) => c.approve(s, z), s.resultApproved),
            child: Text(s.approve),
          ),
        Text(s.waterNow, style: Theme.of(context).textTheme.titleMedium),
        // 1 to 15 minutes (PRD-011); Heartwood's own limits still apply.
        Slider(
          value: _minutes,
          min: 1,
          max: 15,
          divisions: 14,
          label: s.waterFor(minutes),
          semanticFormatterCallback: (v) => s.waterFor(v.round()),
          onChanged: _busy ? null : (v) => setState(() => _minutes = v),
        ),
        FilledButton.tonal(
          onPressed: _busy
              ? null
              : () => _ask(
                  (c, s, z) => c.water(s, z, Duration(minutes: minutes)),
                  s.resultWatering,
                ),
          child: Text(s.waterFor(minutes)),
        ),
        const SizedBox(height: 8),
        Text(s.modeTitle, style: Theme.of(context).textTheme.titleMedium),
        RadioGroup<ZoneMode>(
          groupValue: zone.mode,
          onChanged: (mode) {
            if (_busy || mode == null || mode == zone.mode) return;
            _ask((c, s, z) => c.setMode(s, z, mode), s.resultMode);
          },
          child: Column(
            children: [
              for (final (mode, name, help) in [
                (ZoneMode.watch, s.modeWatch, s.modeWatchHelp),
                (ZoneMode.ask, s.modeAsk, s.modeAskHelp),
                (ZoneMode.auto, s.modeAuto, s.modeAutoHelp),
              ])
                RadioListTile(
                  value: mode,
                  enabled: !_busy,
                  title: Text(name),
                  subtitle: Text(help),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
