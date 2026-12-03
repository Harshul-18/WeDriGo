import 'package:flutter/material.dart';

import '../theme.dart';
import '../../l10n/tr.dart';

/// The chosen start: a date-only UTC day and minutes since local midnight.
typedef StartChoice = ({DateTime day, int minutes});

/// One dialog for the start: month calendar on top, 24 h time wheel below.
/// [day] and the bounds are date-only UTC values. Null when cancelled.
Future<StartChoice?> showStartPicker(
  BuildContext context, {
  required DateTime day,
  required int minutes,
  required DateTime firstDate,
  required DateTime lastDate,
  required DateTime today,
}) =>
    showDialog<StartChoice>(
      context: context,
      builder: (_) => _StartPickerDialog(
        day: day,
        minutes: minutes,
        firstDate: firstDate,
        lastDate: lastDate,
        today: today,
      ),
    );

class _StartPickerDialog extends StatefulWidget {
  final DateTime day;
  final int minutes;
  final DateTime firstDate;
  final DateTime lastDate;
  final DateTime today;

  const _StartPickerDialog({
    required this.day,
    required this.minutes,
    required this.firstDate,
    required this.lastDate,
    required this.today,
  });

  @override
  State<_StartPickerDialog> createState() => _StartPickerDialogState();
}

class _StartPickerDialogState extends State<_StartPickerDialog> {
  static const _step = 10; // forecast steps are 10 minutes

  late DateTime _day = widget.day;
  late int _minutes = (widget.minutes ~/ _step) * _step;

  /// The calendar works with local dates; the app keeps UTC date-only days.
  static DateTime _local(DateTime d) => DateTime(d.year, d.month, d.day);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CalendarDatePicker(
                initialDate: _local(_day),
                firstDate: _local(widget.firstDate),
                lastDate: _local(widget.lastDate),
                currentDate: _local(widget.today),
                onDateChanged: (d) => setState(() => _day = DateTime.utc(d.year, d.month, d.day)),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(tr('Start time (local)'),
                          style: AppText.subhead.copyWith(color: scheme.onSurfaceVariant)),
                    ),
                    _NumberBox(
                      key: const ValueKey('start-picker-hour'),
                      value: _minutes ~/ 60,
                      values: List.generate(24, (h) => h),
                      onChanged: (h) => setState(() => _minutes = h * 60 + _minutes % 60),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text(':', style: AppText.title2),
                    ),
                    _NumberBox(
                      key: const ValueKey('start-picker-minute'),
                      value: _minutes % 60,
                      values: List.generate(60 ~/ _step, (i) => i * _step),
                      onChanged: (m) => setState(() => _minutes = (_minutes ~/ 60) * 60 + m),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop((day: _day, minutes: _minutes)),
                      child: const Text('OK'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A two-digit dropdown, styled like the boxes of the Google time picker.
class _NumberBox extends StatelessWidget {
  final int value;
  final List<int> values;
  final ValueChanged<int> onChanged;

  const _NumberBox({super.key, required this.value, required this.values, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          menuMaxHeight: 280,
          borderRadius: BorderRadius.circular(12),
          style: AppText.title2.copyWith(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w500),
          items: [
            for (final v in values) DropdownMenuItem(value: v, child: Text(v.toString().padLeft(2, '0'))),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }
}
