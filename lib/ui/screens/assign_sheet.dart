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
import '../../l10n/tr.dart';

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
    final onJob = [for (final j in team) j.assignee];
    final teamSize = onJob.length + _people.length;
    final missing = AppState.minTeamSize - teamSize;
    final canSubmit =
        selectedAreAvailable && _people.isNotEmpty && missing <= 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSizes.page),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(tr('Assign job')),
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
                      ? trf('{0} close to the limit', [a.tightMargins.first.rule.label])
                      : tr('All limits hold during the work'),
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
                      trf('{0}: the work must end on time.', [turnText(turn)]),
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
          _TeamSummary(
            onJob: onJob,
            selected: _people.toList(),
            missing: missing,
            onRemove: (name) => setState(() => _people.remove(name)),
          ),
          // Only the list scrolls: the team and the button stay in view.
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(left: 16, bottom: 6),
                    child: Text(
                      existingJob == null
                          ? tr('Tap technicians to add them to the team.')
                          : tr('Tap a technician to add them to the team.'),
                      style: AppText.footnote,
                    ),
                  ),
                  InsetCard(
                    children: [
                      for (final name in app.assignablePeople)
                        () {
                          final alreadyAssigned = onJob.contains(name);
                          final busy = alreadyAssigned
                              ? tr('Already on this job')
                              : app.busyReason(name, slot);
                          final picked = _people.contains(name);
                          // Only what matters for the choice: busy, or this phone.
                          final detail = [
                            if (name == me) tr('This phone, for testing'),
                            ?busy,
                          ].join(' · ');
                          final enabled = busy == null || picked;
                          final on = picked || alreadyAssigned;
                          // A checkbox row, so screen readers say "checked" or
                          // "not checked" and that several can be picked.
                          return MergeSemantics(
                            child: Semantics(
                              checked: on,
                              enabled: enabled,
                              hint: !enabled
                                  ? null
                                  : picked
                                  ? tr('Double tap to remove from the team')
                                  : tr('Double tap to add to the team'),
                              child: ListRow(
                                title: name,
                                titleStyle: on
                                    ? AppText.body.copyWith(
                                        fontWeight: FontWeight.w600,
                                      )
                                    : null,
                                detail: detail.isEmpty ? null : detail,
                                enabled: enabled,
                                background: picked
                                    ? AppColors.accentTint
                                    : null,
                                leading: ExcludeSemantics(
                                  child: Icon(
                                    on
                                        ? Icons.check_box
                                        : Icons.check_box_outline_blank,
                                    color: on
                                        ? AppColors.accent
                                        : AppColors.grey,
                                    size: 26,
                                  ),
                                ),
                                onTap: alreadyAssigned
                                    ? null
                                    : () => setState(() {
                                        if (!_people.add(name))
                                          _people.remove(name);
                                      }),
                              ),
                            ),
                          );
                        }(),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          PillButton(
            existingJob != null
                ? (_people.isEmpty
                      ? tr('Choose a technician')
                      : missing > 0
                      ? trf('Select {0} more', [missing])
                      : _people.length == 1
                      ? tr('Add technician')
                      : trf('Add {0} technicians', [_people.length]))
                : (missing > 0
                      ? (missing == 1 ? tr('Select 1 more technician') : trf('Select {0} more technicians', [missing]))
                      : trf('Assign {0} technicians', [_people.length])),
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
                          tr('Could not assign'),
                          error.message.toString(),
                        );
                      }
                      return;
                    } on StateError catch (error) {
                      if (context.mounted) {
                        showMessage(
                          context,
                          tr('Could not assign'),
                          error.message.toString(),
                        );
                      }
                      return;
                    }
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    final message = existingJob == null
                        ? trf('Assigned to {0}.', [names.join(tr(' and '))])
                        : trf('Added {0} to this job.', [names.join(tr(' and '))]);
                    // Above the button that opened the sheet, once the sheet
                    // is gone and the page has laid out the new state.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      showToastAbove(
                        widget.anchor,
                        message,
                        actionLabel: existingJob == null ? tr('Undo') : null,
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

/// The team as it stands: who is already on the job, who is picked now, and
/// how many more are needed. Each picked name can be removed here, so the
/// manager sees the whole team without scrolling the list.
class _TeamSummary extends StatelessWidget {
  final List<String> onJob;
  final List<String> selected;
  final int missing;
  final ValueChanged<String> onRemove;

  const _TeamSummary({
    required this.onJob,
    required this.selected,
    required this.missing,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final size = onJob.length + selected.length;
    final ready = missing <= 0;
    final status = ready
        ? trf('Team of {0} ready', [size])
        : size == 0
        ? trf('Pick at least {0} technicians', [AppState.minTeamSize])
        : trf('Pick {0} more: technicians never work alone', [missing]);
    final names = [...onJob, ...selected];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: ready ? AppColors.goTint : AppColors.greyTint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Read out whenever the team changes.
          Semantics(
            liveRegion: true,
            label: names.isEmpty
                ? trf('Team: nobody picked yet. {0}.', [status])
                : trf('Team: {0}. {1}.', [names.join(', '), status]),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  Icon(
                    ready ? Icons.check_circle : Icons.group_outlined,
                    size: 20,
                    color: ready ? AppColors.goStrong : AppColors.greyStrong,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status,
                      style: AppText.subhead.copyWith(
                        color: ready ? AppColors.goStrong : AppColors.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '$size / ${AppState.minTeamSize}+',
                    style: AppText.subhead.copyWith(
                      fontFeatures: tabularFigures,
                      color: ready ? AppColors.goStrong : AppColors.greyStrong,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (names.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final name in onJob)
                  Chip(
                    avatar: const Icon(Icons.lock_outline, size: 16),
                    label: Text(trf('{0} · on job', [name])),
                    labelStyle: AppText.footnote.copyWith(
                      color: AppColors.text,
                    ),
                    backgroundColor: AppColors.card,
                    side: const BorderSide(color: AppColors.cardBorder),
                  ),
                for (final name in selected)
                  InputChip(
                    label: Text(name),
                    labelStyle: AppText.footnote.copyWith(
                      color: AppColors.text,
                      fontWeight: FontWeight.w600,
                    ),
                    backgroundColor: AppColors.card,
                    side: const BorderSide(color: AppColors.accent),
                    deleteIcon: const Icon(Icons.close, size: 18),
                    deleteButtonTooltipMessage: trf('Remove {0} from the team', [name]),
                    onDeleted: () => onRemove(name),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
