import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';

/// Everyone on [jobs] (one task on one day, possibly several teams): the
/// manager ticks who leaves. Nobody who has a partner may be left alone
/// ([AppState.unassignProblem]). Returns the removed jobs (empty if
/// cancelled).
Future<List<AssignedJob>> showUnassignSheet(
  BuildContext context,
  List<AssignedJob> jobs,
) async =>
    await showAppSheet<List<AssignedJob>>(
      context,
      (_) => _UnassignSheet(jobs),
    ) ??
    const [];

class _UnassignSheet extends StatefulWidget {
  final List<AssignedJob> jobs;

  const _UnassignSheet(this.jobs);

  @override
  State<_UnassignSheet> createState() => _UnassignSheetState();
}

class _UnassignSheetState extends State<_UnassignSheet> {
  /// Job ids of the people who leave.
  final Set<String> _leaving = {};
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    // Still assigned (an Undo elsewhere or a check-out may change this).
    final people = [
      for (final j in widget.jobs)
        if (app.assigned.any((a) => a.id == j.id)) j,
    ];
    if (people.isEmpty) return const SizedBox(height: 120);
    final first = people.first;
    final staying = [
      for (final j in people)
        if (!_leaving.contains(j.id)) j.assignee,
    ];
    final leaving = [
      for (final j in people)
        if (_leaving.contains(j.id)) j.assignee,
    ];
    final everyone = staying.isEmpty;
    final problem = app.unassignProblem(_leaving);
    final canSubmit = leaving.isNotEmpty && problem == null && !_busy;

    final String status;
    final Color tint;
    final Color ink;
    if (leaving.isEmpty) {
      status = 'Tick who to unassign.';
      tint = AppColors.greyTint;
      ink = AppColors.text;
    } else if (problem != null) {
      status = problem;
      tint = AppColors.noGoTint;
      ink = AppColors.noGoStrong;
    } else if (everyone) {
      status = 'Everyone leaves. The job is taken back.';
      tint = AppColors.delayTint;
      ink = AppColors.delayStrong;
    } else {
      status =
          '${staying.join(', ')} stay${staying.length == 1 ? 's' : ''} on the job.';
      tint = AppColors.goTint;
      ink = AppColors.goStrong;
    }

    /// Who [j] works with, for the row's grey line.
    String partners(AssignedJob j) {
      final others = [
        for (final m in app.activeTeamFor(j))
          if (m.id != j.id) m.assignee,
      ];
      return others.isEmpty
          ? 'Alone · needs a partner'
          : 'With ${others.join(' and ')}';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSizes.page),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader('Unassign'),
          Text(
            '${first.taskLabel} · ${formatDay(first.start)}',
            style: AppText.headline.copyWith(fontFeatures: tabularFigures),
          ),
          Text(
            '${first.siteLabel} · ${people.length} technician${people.length == 1 ? '' : 's'}',
            style: AppText.subhead,
          ),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                color: tint,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                status,
                key: const ValueKey('unassign-status'),
                style: AppText.subhead.copyWith(
                  color: ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: InsetCard(
                children: [
                  for (final member in people)
                    () {
                      final out = _leaving.contains(member.id);
                      return MergeSemantics(
                        child: Semantics(
                          checked: out,
                          hint: out
                              ? 'Double tap to keep on the job'
                              : 'Double tap to unassign',
                          child: ListRow(
                            key: ValueKey('unassign-${member.assignee}'),
                            title: member.assignee,
                            titleStyle: out
                                ? AppText.body.copyWith(
                                    color: AppColors.secondary,
                                    decoration: TextDecoration.lineThrough,
                                  )
                                : null,
                            detail: out
                                ? 'Leaves the job'
                                : '${formatSlot(member.start, member.end)} · ${partners(member)}',
                            background: out ? AppColors.noGoTint : null,
                            leading: ExcludeSemantics(
                              child: Icon(
                                out
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                                color: out
                                    ? AppColors.noGoStrong
                                    : AppColors.grey,
                                size: 26,
                              ),
                            ),
                            onTap: () => setState(() {
                              if (!_leaving.add(member.id)) {
                                _leaving.remove(member.id);
                              }
                            }),
                          ),
                        ),
                      );
                    }(),
                ],
              ),
            ),
          ),
          if (!everyone)
            TextButton(
              key: const ValueKey('unassign-everyone'),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.text,
                minimumSize: const Size.fromHeight(AppSizes.touch),
              ),
              onPressed: () => setState(
                () => _leaving.addAll([for (final j in people) j.id]),
              ),
              child: const Text('Select everyone'),
            )
          else
            const SizedBox(height: 16),
          PillButton(
            leaving.isEmpty
                ? 'Choose who to unassign'
                : everyone && leaving.length > 2
                ? 'Unassign everyone'
                : leaving.length <= 2
                ? 'Unassign ${leaving.join(' and ')}'
                : 'Unassign ${leaving.length} technicians',
            key: const ValueKey('unassign-confirm'),
            busy: _busy,
            onPressed: !canSubmit
                ? null
                : () async {
                    setState(() => _busy = true);
                    final removed = await app.unassignJobs({..._leaving});
                    if (context.mounted) Navigator.of(context).pop(removed);
                  },
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
