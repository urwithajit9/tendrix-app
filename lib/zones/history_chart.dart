import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/session.dart';
import '../l10n/app_localizations.dart';
import '../sites/site_data.dart';
import 'texts.dart';

enum HistoryRange {
  day(1, 30 * 60),
  week(7, 3 * 3600),
  month(30, 3 * 3600);

  const HistoryRange(this.days, this.gapS);
  final int days;

  /// Readings further apart than this are not joined by a line.
  final int gapS;
}

class History {
  const History({
    required this.from,
    required this.to,
    required this.points,
    required this.waterings,
  });
  final int from;
  final int to;
  final List<Point> points;

  /// Start and end of each time the valve was open.
  final List<(int, int)> waterings;
}

typedef HistoryQuery = ({
  String site,
  int sensor,
  int valve,
  HistoryRange range,
});

final historyProvider = FutureProvider.autoDispose
    .family<History, HistoryQuery>((ref, q) async {
      final canopy = ref.watch(canopyProvider);
      final to = ref.watch(nowProvider)().millisecondsSinceEpoch ~/ 1000;
      final from = to - q.range.days * 86400;
      final (points, closed) = await (
        canopy.readings(
          q.site,
          q.sensor,
          ReadingKind.moisture,
          from: from,
          to: to,
          hourly: q.range != HistoryRange.day,
        ),
        canopy.events(q.site, from: from, to: to, kind: 'valve_closed'),
      ).wait;
      return History(
        from: from,
        to: to,
        points: points..sort((a, b) => a.at.compareTo(b.at)),
        waterings: [
          for (final e in closed)
            if (e.valve == q.valve && (e.ranS ?? 0) > 0) (e.at - e.ranS!, e.at),
        ],
      );
    }, retry: (_, _) => null);

/// Moisture with its target band, and a bar for each watering (APP-007).
class HistoryChart extends ConsumerStatefulWidget {
  const HistoryChart({
    required this.site,
    required this.zone,
    required this.profile,
    super.key,
  });
  final String site;
  final Zone zone;
  final Profile? profile;

  @override
  ConsumerState<HistoryChart> createState() => _HistoryChartState();
}

class _HistoryChartState extends ConsumerState<HistoryChart> {
  HistoryRange _range = HistoryRange.day;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final sensor = widget.zone.sensorIds.firstOrNull;
    final profile = widget.profile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final (range, name) in [
              (HistoryRange.day, s.range24h),
              (HistoryRange.week, s.range7d),
              (HistoryRange.month, s.range30d),
            ])
              ChoiceChip(
                label: Text(name),
                selected: range == _range,
                onSelected: (_) => setState(() => _range = range),
              ),
          ],
        ),
        if (sensor == null)
          Text(s.chartEmpty)
        else
          _chart(context, s, (
            site: widget.site,
            sensor: sensor,
            valve: widget.zone.valve,
            range: _range,
          )),
        if (profile != null)
          Text(s.chartTarget(profile.low.round(), profile.high.round())),
      ],
    );
  }

  Widget _chart(BuildContext context, Strings s, HistoryQuery query) {
    final loaded = ref.watch(historyProvider(query));
    final history = loaded.value;
    if (loaded.error case final error?) {
      return Column(
        children: [
          // `(a, b).wait` wraps what went wrong with either.
          Text(
            siteErrorText(s, switch (error) {
              ParallelWaitError(errors: (final AsyncError a?, _)) => a.error,
              ParallelWaitError(errors: (_, final AsyncError b?)) => b.error,
              _ => error,
            }),
          ),
          TextButton(
            onPressed: () => ref.invalidate(historyProvider(query)),
            child: Text(s.retry),
          ),
        ],
      );
    }
    if (history == null) return const LinearProgressIndicator();
    if (history.points.isEmpty) return Text(s.chartEmpty);
    final values = history.points.map((p) => p.value);
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: s.chartSummary(
        values.reduce(math.min).round(),
        values.reduce(math.max).round(),
        values.last.round(),
        history.waterings.length,
      ),
      child: SizedBox(
        height: 200,
        child: CustomPaint(
          painter: HistoryPainter(
            history: history,
            gapS: _range.gapS,
            band: switch (widget.profile) {
              null => null,
              final p => (p.low, p.high),
            },
            line: colors.primary,
            bandColor: colors.primary.withValues(alpha: 0.15),
            water: colors.tertiary,
            grid: colors.outlineVariant,
            label: Theme.of(context).textTheme.bodySmall!,
          ),
        ),
      ),
    );
  }
}

class HistoryPainter extends CustomPainter {
  HistoryPainter({
    required this.history,
    required this.gapS,
    required this.band,
    required this.line,
    required this.bandColor,
    required this.water,
    required this.grid,
    required this.label,
  });
  final History history;
  final int gapS;
  final (double, double)? band;
  final Color line;
  final Color bandColor;
  final Color water;
  final Color grid;
  final TextStyle label;

  static const _bars = 12.0;

  /// The readings as unbroken stretches: a silent sensor leaves a hole rather
  /// than a straight line somebody could take for data.
  static List<List<Point>> stretches(List<Point> points, int gapS) {
    final out = <List<Point>>[];
    for (final p in points) {
      if (out.isEmpty || p.at - out.last.last.at > gapS) out.add([]);
      out.last.add(p);
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTWH(0, 0, size.width, size.height - _bars);
    double x(int at) =>
        (at - history.from) / (history.to - history.from) * plot.width;
    double y(double pct) => plot.bottom - pct.clamp(0, 100) / 100 * plot.height;

    if (band case (final low, final high)) {
      canvas.drawRect(
        Rect.fromLTRB(0, y(high), plot.width, y(low)),
        Paint()..color = bandColor,
      );
    }
    for (final pct in const [0.0, 50.0, 100.0]) {
      canvas.drawLine(
        Offset(0, y(pct)),
        Offset(plot.width, y(pct)),
        Paint()..color = grid,
      );
      final text = TextPainter(
        text: TextSpan(text: '${pct.round()}', style: label),
        textDirection: TextDirection.ltr,
      )..layout();
      // Inside the plot, whichever edge the line is at.
      text.paint(canvas, Offset(2, pct == 0 ? y(0) - text.height : y(pct)));
      text.dispose();
    }

    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round;
    for (final stretch in stretches(history.points, gapS)) {
      final first = Offset(x(stretch.first.at), y(stretch.first.value));
      if (stretch.length == 1) {
        canvas.drawCircle(first, 2, Paint()..color = line);
        continue;
      }
      final path = Path()..moveTo(first.dx, first.dy);
      for (final p in stretch.skip(1)) {
        path.lineTo(x(p.at), y(p.value));
      }
      canvas.drawPath(path, stroke);
    }

    for (final (start, end) in history.waterings) {
      final left = x(math.max(start, history.from));
      canvas.drawRect(
        // Five minutes in a month is less than a pixel wide.
        Rect.fromLTRB(
          left,
          plot.bottom + 2,
          math.max(x(end), left + 2),
          size.height,
        ),
        Paint()..color = water,
      );
    }
  }

  @override
  bool shouldRepaint(HistoryPainter old) =>
      old.history != history || old.band != band || old.line != line;
}
