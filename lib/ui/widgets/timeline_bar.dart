import 'package:flutter/material.dart';

import '../../core/engine.dart';
import '../../core/format.dart';
import '../../core/rules.dart';
import '../../core/weather.dart';
import '../theme.dart';
import '../../l10n/tr.dart';

/// A bar from [from] to [to], one colour per 10-minute step: green when all
/// limits hold, amber when a value is within 10 % of a limit (information
/// only), red when a limit breaks. The work slot is outlined.
///
/// With [onSlotDrag] the outlined slot can be dragged sideways between
/// [slotMin] and [slotMax] (its earliest and latest start), in 10-minute
/// steps. [slotOk] false outlines it in red: a limit breaks there.
class TimelineBar extends StatefulWidget {
  final List<WeatherRow> rows;
  final TaskRule task;
  final DateTime from;
  final DateTime to;
  final TimeSlot? slot;

  /// Label under the left end, e.g. "Now" or "00".
  final String? startLabel;

  /// Called with the new start while the slot is dragged.
  final ValueChanged<DateTime>? onSlotDrag;

  /// Called when the slot is let go.
  final VoidCallback? onSlotDragEnd;
  final DateTime? slotMin;
  final DateTime? slotMax;
  final bool slotOk;

  const TimelineBar({
    super.key,
    required this.rows,
    required this.task,
    required this.from,
    required this.to,
    this.slot,
    this.startLabel,
    this.onSlotDrag,
    this.onSlotDragEnd,
    this.slotMin,
    this.slotMax,
    this.slotOk = true,
  });

  bool get draggable => onSlotDrag != null && slot != null && slotMin != null && slotMax != null && slotMax!.isAfter(slotMin!);

  @override
  State<TimelineBar> createState() => _TimelineBarState();
}

class _TimelineBarState extends State<TimelineBar> {
  /// Where the drag started (pointer x) and the slot's start then.
  double _grabX = 0;
  DateTime? _grabStart;

  List<WeatherRow> get rows => widget.rows;
  TaskRule get task => widget.task;
  DateTime get from => widget.from;
  DateTime get to => widget.to;
  TimeSlot? get slot => widget.slot;
  String? get startLabel => widget.startLabel;

  void _drag(double dx, double width) {
    final grab = _grabStart;
    if (grab == null || width <= 0) return;
    final total = to.difference(from).inMinutes;
    final minutes = (dx - _grabX) / width * total;
    final steps = (minutes / forecastStep.inMinutes).round();
    var start = grab.add(forecastStep * steps);
    if (start.isBefore(widget.slotMin!)) start = widget.slotMin!;
    if (start.isAfter(widget.slotMax!)) start = widget.slotMax!;
    if (start != slot!.start) widget.onSlotDrag!(start);
  }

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
    final drag = widget.draggable;
    final edge = widget.slotOk ? AppColors.text : AppColors.noGoIcon;
    final box = BoxDecoration(
      border: Border.all(color: edge, width: drag ? 3 : 2),
      borderRadius: BorderRadius.circular(6),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (context, size) {
          double x(DateTime t) => (t.difference(from).inMinutes / total).clamp(0, 1) * size.maxWidth;
          return SizedBox(
            height: drag ? 36 : 22,
            child: Stack(
              children: [
                Positioned.fill(
                  top: drag ? 8 : 4,
                  bottom: drag ? 8 : 4,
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
                    child: !drag
                        ? Container(decoration: box)
                        : MouseRegion(
                            cursor: _grabStart == null ? SystemMouseCursors.grab : SystemMouseCursors.grabbing,
                            child: GestureDetector(
                              key: const ValueKey('slot-handle'),
                              behavior: HitTestBehavior.opaque,
                              onHorizontalDragStart: (d) => setState(() {
                                _grabX = d.globalPosition.dx;
                                _grabStart = s.start;
                              }),
                              onHorizontalDragUpdate: (d) => _drag(d.globalPosition.dx, size.maxWidth),
                              onHorizontalDragEnd: (_) {
                                setState(() => _grabStart = null);
                                widget.onSlotDragEnd?.call();
                              },
                              onHorizontalDragCancel: () {
                                setState(() => _grabStart = null);
                                widget.onSlotDragEnd?.call();
                              },
                              child: Container(
                                decoration: box,
                                alignment: Alignment.center,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  decoration: BoxDecoration(color: edge, borderRadius: BorderRadius.circular(4)),
                                  child: const Icon(Icons.drag_indicator_rounded, size: 16, color: Colors.white),
                                ),
                              ),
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
            Text(trf('+{0} h', [to.difference(from).inHours]), style: AppText.caption),
          ],
        ),
        const SizedBox(height: 8),
        // What the colours and the outline mean.
        Wrap(spacing: 12, runSpacing: 4, children: [
          _key(AppColors.go, tr('Limits hold')),
          _key(AppColors.delay, tr('Close to a limit')),
          _key(AppColors.noGo, tr('Limit broken')),
          if (s != null) _key(null, tr('Work slot')),
        ]),
        if (drag) ...[
          const SizedBox(height: 6),
          Text(
            widget.slotOk
                ? tr('Drag the black box to move the work slot.')
                : tr('A limit breaks at this time. Let go to snap to the nearest safe time.'),
            key: const ValueKey('slot-hint'),
            style: AppText.caption.copyWith(color: widget.slotOk ? null : AppColors.text, fontWeight: widget.slotOk ? null : FontWeight.w600),
          ),
        ],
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
