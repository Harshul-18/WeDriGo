import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/engine.dart';
import '../../core/explain.dart' show turnText;
import '../../core/format.dart';
import '../../state/app_state.dart';
import '../../data/repositories.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';
import '../widgets/verdict.dart';

/// [turn]: weather that breaks a limit soon after the slot, shown so the
/// manager assigns knowing it. [anchor]: a context inside the [ToastAnchor]
/// around the button that opened the sheet; "Assigned to …" pops up above
/// that button.
Future<void> showAssignSheet(
  BuildContext context,
  Assessment? a, {
  AssignedJob? existingJob,
  StepCheck? turn,
  BuildContext? anchor,
}) => showAppSheet<void>(
  context,
  (_) => _AssignSheet(
    a,
    existingJob: existingJob,
    turn: turn,
    anchor: anchor ?? context,
  ),
);

/// Pick a team for a day's work slot. Busy technicians are greyed out.
class _AssignSheet extends StatefulWidget {
  final Assessment? a;
  final AssignedJob? existingJob;
  final StepCheck? turn;
  final BuildContext anchor;

  const _AssignSheet(
    this.a, {
    this.existingJob,
    this.turn,
    required this.anchor,
  }) : assert(a != null || existingJob != null);

  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  final Set<String> _people = {};

  @override
  void initState() {
    super.initState();
    // Answering a technician's request: that technician is picked already.
    final app = context.read<AppState>();
    final asked = app.openedRequest;
    if (widget.existingJob == null &&
        asked != null &&
        asked.taskId == widget.a!.task.id &&
        app.assignablePeople.contains(asked.technician)) {
      _people.add(asked.technician);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final existingJob = widget.existingJob;
    final a = widget.a;
    final slot = existingJob == null
        ? a!.workSlot!
        : TimeSlot(existingJob.start, existingJob.end);
    final taskLabel = existingJob?.taskLabel ?? a!.task.label;
    final siteLabel = existingJob?.siteLabel ?? a!.site.label;
    final team = existingJob == null
        ? const <AssignedJob>[]
        : app
              .teamFor(existingJob)
              .where((j) => j.status != AssignedStatus.done)
              .toList();
    final me = app.phoneTechnician;
    final selectedAreAvailable = _people.every(
      (name) =>
          !team.any((j) => j.assignee == name) &&
          app.busyReason(name, slot) == null,
    );
    final canSubmit =
        selectedAreAvailable &&
        (existingJob == null ? _people.length >= 2 : _people.isNotEmpty);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSizes.page),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader('Assign job'),
          Text(
            '$taskLabel · ${formatDay(slot.start)} · ${formatSlot(slot.start, slot.end)}',
            style: AppText.headline.copyWith(fontFeatures: tabularFigures),
          ),
          Text(siteLabel, style: AppText.subhead),
          if (a != null) ...[
            const SizedBox(height: 8),
            // What the technician walks into: the verdict and what to watch.
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                VerdictBadge(a.decision),
                Text(
                  a.caution
                      ? '${a.tightMargins.first.rule.label} close to the limit'
                      : 'All limits hold during the work',
                  style: AppText.subhead,
                ),
              ],
            ),
          ],
          if (widget.turn case final turn? when existingJob == null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  const StatusDot(AppColors.warning),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${turnText(turn)}: the work must end on time.',
                      style: AppText.subhead.copyWith(
                        color: AppColors.warningText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Text(
            existingJob == null
                ? 'Select at least two technicians to work together.'
                : 'Choose another technician to join ${team.map((j) => j.assignee).join(' and ')}.',
            style: AppText.subhead,
          ),
          InsetCard(
            children: [
              for (final name in app.assignablePeople)
                () {
                  final alreadyAssigned = team.any((j) => j.assignee == name);
                  final busy = alreadyAssigned
                      ? 'Already on this job'
                      : app.busyReason(name, slot);
                  // Only what matters for the choice: busy, or this phone.
                  final detail = [
                    if (name == me) 'This phone, for testing',
                    ?busy,
                  ].join(' · ');
                  return ListRow(
                    title: name,
                    detail: detail.isEmpty ? null : detail,
                    enabled: busy == null || _people.contains(name),
                    checked: _people.contains(name),
                    onTap: () => setState(() {
                      if (!_people.add(name)) _people.remove(name);
                    }),
                  );
                }(),
            ],
          ),
          const SizedBox(height: 24),
          PillButton(
            existingJob != null
                ? (_people.isEmpty ? 'Choose a technician' : 'Add technician')
                : (_people.length < 2
                      ? 'Select at least two technicians'
                      : 'Assign ${_people.length} technicians'),
            onPressed: !canSubmit
                ? null
                : () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final names = _people.toList();
                    final List<AssignedJob> jobs;
                    try {
                      jobs = existingJob == null
                          ? await app.assignTeam(a!, names)
                          : await app.addTechniciansToJob(
                              existingJob.id,
                              names,
                            );
                    } on ArgumentError catch (error) {
                      if (context.mounted) {
                        showMessage(
                          context,
                          'Could not assign',
                          error.message.toString(),
                        );
                      }
                      return;
                    } on StateError catch (error) {
                      if (context.mounted) {
                        showMessage(
                          context,
                          'Could not assign',
                          error.message.toString(),
                        );
                      }
                      return;
                    }
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    final message = existingJob == null
                        ? 'Assigned to ${names.join(' and ')}.'
                        : 'Added ${names.join(' and ')} to this job.';
                    // Above the button that opened the sheet, once the sheet
                    // is gone and the page has laid out the new state.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      showToastAbove(
                        widget.anchor,
                        message,
                        actionLabel: existingJob == null ? 'Undo' : null,
                        onAction: existingJob == null
                            ? () => app.unassignTeam(jobs.first.id)
                            : null,
                        fallback: messenger,
                      );
                    });
                  },
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
