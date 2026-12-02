import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/engine.dart';
import '../../core/format.dart';
import '../../data/people.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';

Future<void> showAssignSheet(BuildContext context, Assessment a) =>
    showAppSheet<void>(context, (_) => _AssignSheet(a));

/// Pick a technician for a day's work slot. Busy technicians are greyed out.
class _AssignSheet extends StatefulWidget {
  final Assessment a;

  const _AssignSheet(this.a);

  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  String? _person;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final slot = widget.a.workSlot!;
    final day = formatWeekday(siteDay(slot.start));
    final me = app.profile?.name;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSizes.page),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader('Assign job'),
          Text(
            '${widget.a.task.label} · ${formatDay(slot.start)} · ${formatSlot(slot.start, slot.end)}',
            style: AppText.subhead,
          ),
          const SectionHeader('Technician'),
          InsetCard(children: [
            for (final name in [for (final t in demoTechnicians) t.name, ?me])
              () {
                final busy = app.busyReason(name, slot);
                final testing = name == me ? 'This phone, for testing · ' : '';
                return ListRow(
                  title: name,
                  detail: testing + (busy ?? 'Free on $day'),
                  enabled: busy == null,
                  checked: name == _person,
                  onTap: () => setState(() => _person = name),
                );
              }(),
          ]),
          const SizedBox(height: 24),
          PillButton(
            _person == null ? 'Choose a technician' : 'Assign to $_person',
            onPressed: _person == null
                ? null
                : () async {
                    final person = _person!;
                    await app.assign(widget.a, person);
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    showToast(context, '$person has the job in My jobs.');
                  },
          ),
          const SizedBox(height: 8),
          Text(
            _person == null
                ? 'The technician gets the job on their phone.'
                : '$_person gets the job on their phone, with the climb-down alarm set at the start.',
            style: AppText.footnote,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
