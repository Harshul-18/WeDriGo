import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/reason_endpoint.dart';
import '../../core/calendar_export.dart';
import '../../core/engine.dart';
import '../../core/format.dart';
import '../../core/reason_rows.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../platform/save_file.dart';
import '../widgets/start_picker.dart';
import 'plan_parts.dart';
import 'plan_screen.dart' show FormRow, needsText;

/// One technician check and the reason text a server wrote for it, if any.
typedef TechnicianCheck = ({CheckResult check, Reason? reason});

/// The technician's Plan tab: the task form, then why (short rows generated
/// from the check), and the status with the next action pinned at the bottom.
class TechnicianPlanScreen extends StatefulWidget {
  const TechnicianPlanScreen({super.key});

  @override
  State<TechnicianPlanScreen> createState() => _TechnicianPlanScreenState();
}

class _TechnicianPlanScreenState extends State<TechnicianPlanScreen>
    with AutoCheck<TechnicianPlanScreen, TechnicianCheck> {
  @override
  Future<TechnicianCheck> runCheck(AppState app) async {
    final check = await app.checkTechnicianForm();
    final reason = await reasonEndpoint.reasonFor(check.assessment);
    return (check: check, reason: reason);
  }

  /// "Blade delamination repair · Thu 5 Feb, 08:00" for the form as it is now.
  @override
  String formLabel(AppState app) {
    final f = app.form;
    final when = '${formatRelativeDay(f.day, app.clock.today)}, ${formatMinutes(f.startMinutes)}';
    final task = app.planTask;
    return task == null ? when : '${task.label} · $when';
  }

  Assessment? get _assessment => result?.check.assessment;

  WorkStatus _status(AppState app) {
    if (app.planTask == null) return WorkStatus.none;
    if (busy) return WorkStatus.checking;
    if (_assessment != null) return WorkStatus.of(_assessment!);
    return WorkStatus.unknown;
  }

  /// One button for the start: calendar on top, time below, in one dialog.
  Future<void> _pickStart(AppState app) async {
    final f = app.form;
    final days = app.pickerDays(app.siteById(f.siteId));
    final choice = await showStartPicker(
      context,
      day: f.day,
      minutes: f.startMinutes,
      firstDate: days.first,
      lastDate: days.last,
      today: app.clock.today,
    );
    if (choice == null || !mounted) return;
    app.update(() {
      f.day = choice.day;
      f.startMinutes = choice.minutes;
    });
  }

  /// On a Delay: the suggested start, if the start picker can take it.
  ({DateTime day, int minutes})? _suggestedStart(AppState app) {
    final a = _assessment;
    if (a == null || a.decision != Decision.delay) return null;
    final start = a.workSlot!.start;
    final day = siteDay(start);
    if (!app.pickerDays(app.siteById(app.form.siteId)).contains(day)) return null;
    return (day: day, minutes: siteMinutes(start));
  }

  bool _searching = false;

  /// The task as a calendar file: the work slot from the check (Go: the
  /// planned slot; Delay: the later safe slot), at the chosen site, with the
  /// verdict and reasons as at export time.
  Future<void> _exportCalendar(AppState app) async {
    final task = app.planTask;
    if (task == null) return;
    final f = app.form;
    final site = app.siteById(f.siteId);
    // Only use the verdict if it was checked for the inputs shown now.
    final a = _assessment != null && checkedLabel == formLabel(app) ? _assessment : null;
    final need = task.window ?? const Duration(hours: 8);
    final slot = a?.workSlot;
    final start = slot?.start ?? siteTimeToUtc(f.day, f.startMinutes);
    final end = slot?.end ?? start.add(need);
    final noGo = a?.decision == Decision.noGo;

    final details = <String>[
      'Work slot: ${formatDayTime(start)}–${formatClock(end)} (local time at the site)',
      'Site: ${site.label} (${site.lat.toStringAsFixed(4)}, ${site.lon.toStringAsFixed(4)})',
      if (a != null) 'WeDriGo at export: ${WorkStatus.of(a).text}. ${actionLine(a)}',
      if (a != null) ...reasonRows(a).map((r) => '- $r'),
      needsText(task),
    ];
    final ics = buildIcs(
      uid: '${task.id}-${icsTime(start)}-${site.id}@wedrigo',
      start: start,
      end: end,
      now: app.clock.now,
      summary: noGo ? '${task.label} (NO-GO: no safe window)' : task.label,
      location: site.label,
      geo: (lat: site.lat, lon: site.lon),
      description: details.join('\n'),
    );
    final day = icsTime(start).substring(0, 8);
    final ok = await saveTextFile('wedrigo-${task.id}-$day.ics', ics, 'text/calendar');
    if (!mounted) return;
    showToast(
      context,
      ok
          ? 'Calendar file saved: ${task.label}, ${formatDayTime(start)}.'
          : 'Calendar export is not available on this device yet.',
    );
  }

  /// NO-GO: moves the start to the first safe slot on a later day.
  Future<void> _findNextSafeDay(AppState app) async {
    setState(() => _searching = true);
    try {
      final slot = await app.findNextSafeSlot();
      if (!mounted) return;
      if (slot == null) {
        showToast(context, 'No safe slot in the next days between 07:00 and 19:00.');
        return;
      }
      app.update(() {
        app.form.day = siteDay(slot.start);
        app.form.startMinutes = siteMinutes(slot.start);
      });
    } catch (e) {
      if (mounted) showToast(context, describeCheckError(e));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// NO-GO: simulated SMS to the site manager chosen in setup.
  Future<void> _tellManager(AppState app) async {
    final a = _assessment;
    if (a == null) return;
    await app.tellManager(a);
    if (mounted) showToast(context, 'SMS sent to ${app.managerName} (simulated).');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    watchForm(app);
    final f = app.form;
    final status = _status(app);
    final suggested = _suggestedStart(app);
    final reason = result?.reason;
    final note = status.isVerdict ? sourceNote(result?.check.snapshot) : null;
    final danger = status == WorkStatus.noGo && _assessment != null;
    final ({String label, IconData icon, String key, VoidCallback? onTap})? primary = switch (status) {
      WorkStatus.unknown => (label: 'Try again', icon: Icons.refresh_rounded, key: 'retry-button', onTap: check),
      WorkStatus.noGo => (
          label: 'Find the next safe day',
          icon: Icons.event_available_rounded,
          key: 'next-safe-day',
          onTap: _searching ? null : () => _findNextSafeDay(app),
        ),
      _ when suggested != null => (
          label: 'Start at ${formatMinutes(suggested.minutes)}'
              '${suggested.day == f.day ? '' : ', ${formatRelativeDay(suggested.day, app.clock.today)}'}',
          icon: Icons.schedule_rounded,
          key: 'use-suggested',
          onTap: () => app.update(() {
                f.day = suggested.day;
                f.startMinutes = suggested.minutes;
              }),
        ),
      _ => null,
    };

    return PlanPage(
      whenRow: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FormRow(
            'Start',
            trailing: PickerPill(
              key: const ValueKey('start-picker'),
              '${formatRelativeDay(f.day, app.clock.today)}, ${formatMinutes(f.startMinutes)}',
              onTap: () => _pickStart(app),
            ),
          ),
          // Small action under the start: the task as a calendar event (.ics).
          Align(
            alignment: Alignment.center,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: TextButton.icon(
                key: const ValueKey('export-calendar'),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.text,
                  minimumSize: const Size(0, AppSizes.touch),
                  textStyle: AppText.subhead.copyWith(fontWeight: FontWeight.w600),
                ),
                onPressed: app.planTask == null ? null : () => _exportCalendar(app),
                icon: const Icon(Icons.event_outlined, size: 20),
                label: const Text('Add to calendar'),
              ),
            ),
          ),
        ],
      ),
      below: [
        // Nothing to explain until a task is chosen.
        if (status != WorkStatus.none) ...[
          const SizedBox(height: 16),
          _ReasonCard(
            key: const ValueKey('reason-card'),
            status: status,
            assessment: status.isVerdict ? _assessment : null,
            serverText: reason?.source == ReasonSource.endpoint ? reason!.text : null,
            message: switch (status) {
              WorkStatus.checking => 'Checking the forecast for ${formLabel(app)}…',
              WorkStatus.unknown => error ?? 'The check did not finish.',
              _ => null,
            },
          ),
        ],
        if (note != null) SectionNote(note),
      ],
      sheet: status == WorkStatus.none
          ? null
          : StatusSheet(
              status: status,
              action: switch (status) {
                WorkStatus.checking => 'Checking the forecast…',
                WorkStatus.unknown => 'Could not get the forecast',
                _ => actionLine(_assessment!),
              },
              context: status == WorkStatus.checking ? formLabel(app) : checkedLabel,
              busy: busy || _searching,
              buttonLabel: primary?.label,
              buttonIcon: primary?.icon ?? Icons.schedule_rounded,
              buttonKey: primary?.key ?? 'primary-button',
              onButton: primary?.onTap,
              secondaryLabel: danger ? 'Tell ${app.managerName}' : null,
              onSecondary: danger ? () => _tellManager(app) : null,
              onExplain: () => showVerdictHelp(context),
            ),
    );
  }
}

/// The "why" under the form: short rows (hazard, next safe window, close
/// margins) tinted with the verdict's hue. Plain card for checking and errors.
class _ReasonCard extends StatelessWidget {
  final WorkStatus status;
  final Assessment? assessment;
  final String? serverText;
  final String? message;

  const _ReasonCard({
    super.key,
    required this.status,
    this.assessment,
    this.serverText,
    this.message,
  });

  static Color _rowColor(ReasonKind k, WorkStatus s) => switch (k) {
    ReasonKind.ok => AppColors.goIcon,
    ReasonKind.hazard => AppColors.noGoIcon,
    ReasonKind.watch => AppColors.delayIcon,
    ReasonKind.window || ReasonKind.info => s.color,
  };

  static IconData _rowIcon(ReasonKind k) => switch (k) {
    ReasonKind.ok => Icons.check_circle_outline_rounded,
    ReasonKind.hazard => Icons.error_outline_rounded,
    ReasonKind.watch => Icons.warning_amber_rounded,
    ReasonKind.window => Icons.schedule_rounded,
    ReasonKind.info => Icons.info_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final a = assessment;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final children = <Widget>[];

    if (a == null) {
      children.add(
        Text(
          message ?? '',
          style: AppText.body.copyWith(height: 1.4, color: AppColors.secondary),
        ),
      );
    } else {
      if (serverText != null) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(serverText!, style: AppText.body.copyWith(height: 1.4)),
          ),
        );
      }
      final rows = reasonRows(a);
      for (var i = 0; i < rows.length; i++) {
        if (i > 0) children.add(const SizedBox(height: 14));
        children.add(
          ReasonRowView(
            rows[i],
            color: _rowColor(rows[i].kind, status),
            icon: _rowIcon(rows[i].kind),
          ),
        );
      }
    }

    return AnimatedContainer(
      duration: reduce ? Duration.zero : const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        // White like the form card: the status card is the one coloured
        // block; here colour marks only the facts.
        color: AppColors.card,
        border: Border.all(color: AppColors.cardBorder),
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      ),
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topLeft,
          children: [...previous, ?current],
        ),
        child: Column(
          key: ValueKey(
            '${status.name}|${message ?? ''}|${a == null ? '' : actionLine(a)}',
          ),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}
