import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/engine.dart';
import '../../core/format.dart';
import '../../data/people.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';
import '../../core/i18n.dart';

Future<void> showAssignCrewSheet(BuildContext context, Assessment a) =>
    showAppSheet<void>(context, (_) => _AssignCrewSheet(a));

/// Pick a crew for a day's work slot. Busy crews are greyed out.
class _AssignCrewSheet extends StatefulWidget {
  final Assessment a;

  const _AssignCrewSheet(this.a);

  @override
  State<_AssignCrewSheet> createState() => _AssignCrewSheetState();
}

class _AssignCrewSheetState extends State<_AssignCrewSheet> {
  String? _crew;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final slot = widget.a.workSlot!;
    final day = formatWeekday(siteDay(slot.start));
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
          const SectionHeader('Crew'),
          InsetCard(children: [
            for (final crew in crewNames)
              () {
                final busy = app.crewBusy(crew, slot);
                return ListRow(
                  title: crewWithLead(crew, app.profile),
                  detail: busy ?? t('Free on {day}', {'day': day}),
                  enabled: busy == null,
                  checked: crew == _crew,
                  onTap: () => setState(() => _crew = crew),
                );
              }(),
          ]),
          const SizedBox(height: 24),
          PillButton(
            _crew == null ? 'Choose a crew' : t('Assign to {crew}', {'crew': crewWithLead(_crew!, app.profile)}),
            onPressed: _crew == null
                ? null
                : () async {
                    final crew = _crew!;
                    await app.assign(widget.a, crew);
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    showToast(context, t('{crew} has the job in My jobs.', {'crew': crew}));
                  },
          ),
          const SizedBox(height: 8),
          Text(
            _crew == null
                ? t('The crew gets the job on their phones.')
                : t('{crew} gets the job on their phones, with the climb-down alarm set at the start.', {'crew': _crew}),
            style: AppText.footnote,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
