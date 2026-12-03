import 'package:flutter/material.dart';

import '../../core/engine.dart';
import '../../core/format.dart';
import '../../core/rules.dart';
import '../../core/weather.dart';
import '../theme.dart';

/// A bar from [from] to [to], one colour per 10-minute step: green when all
/// limits hold, amber when a value is within 10 % of a limit (information
/// only), red when a limit breaks. The work slot is outlined.
class TimelineBar extends StatelessWidget {
  final List<WeatherRow> rows;
  final TaskRule task;
  final DateTime from;
  final DateTime to;
  final TimeSlot? slot;

  /// Label under the left end, e.g. "Now" or "00".
  final String? startLabel;

  const TimelineBar({
    super.key,
    required this.rows,
    required this.task,
    required this.from,
    required this.to,
    this.slot,
    this.startLabel,
  });

  Color _colour(WeatherRow? row) {
    if (row == null) return AppColors.fill;
    final rule = task.organiserRule;
    if (!checkStep(row, rule).ok) return AppColors.noGo;
    for (final limit in rule.limits) {
      final v = limit.valueIn(row.values);
      if (v != null && limit.margin(v) < limit.tightBand) return AppColors.delay;
    }
    return AppColors.go;
  }

  @override
  Widget build(BuildContext context) {
    final byTime = {for (final r in rows) r.time.millisecondsSinceEpoch: r};
    // Neighbouring steps with the same colour become one segment.
    final segments = <(Color, int)>[];
    for (var t = alignToStep(from); t.isBefore(to); t = t.add(forecastStep)) {
      final c = _colour(byTime[t.millisecondsSinceEpoch]);
      if (segments.isNotEmpty && segments.last.$1 == c) {
        segments.last = (c, segments.last.$2 + 1);
      } else {
        segments.add((c, 1));
      }
    }
    final total = to.difference(from).inMinutes.toDouble();
    final s = slot;
    final quarter = to.difference(from) ~/ 4;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (context, size) {
          double x(DateTime t) => (t.difference(from).inMinutes / total).clamp(0, 1) * size.maxWidth;
          return SizedBox(
            height: 22,
            child: Stack(
              children: [
                Positioned.fill(
                  top: 4,
                  bottom: 4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Row(children: [
                      for (final seg in segments) Expanded(flex: seg.$2, child: Container(color: seg.$1)),
                    ]),
                  ),
                ),
                if (s != null)
                  Positioned(
                    left: x(s.start),
                    width: (x(s.end) - x(s.start)).clamp(2, size.maxWidth),
                    top: 0,
                    bottom: 0,
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: AppColors.text, width: 2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(startLabel ?? formatClock(from), style: AppText.caption),
            for (var i = 1; i < 4; i++) Text(formatClock(from.add(quarter * i)), style: AppText.caption),
            Text('+${to.difference(from).inHours} h', style: AppText.caption),
          ],
        ),
        const SizedBox(height: 8),
        // What the colours and the outline mean.
        Wrap(spacing: 12, runSpacing: 4, children: [
          _key(AppColors.go, 'Limits hold'),
          _key(AppColors.delay, 'Close to a limit'),
          _key(AppColors.noGo, 'Limit broken'),
          if (s != null) _key(null, 'Work slot'),
        ]),
      ],
    );
  }

  /// One legend item: a swatch (outlined box when [colour] is null) and a word.
  static Widget _key(Color? colour, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 14,
          height: 10,
          decoration: BoxDecoration(
            color: colour,
            border: colour == null ? Border.all(color: AppColors.text, width: 2) : null,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 4),
        Text(text, style: AppText.caption),
      ]);
}
