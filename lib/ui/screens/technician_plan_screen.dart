import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
import 'demo_panel.dart';
import 'plan_screen.dart' show FormRow, SiteMenu, needsText;
import 'settings_screen.dart';

/// The answer at the top of the technician screen. Each status has a deep
/// tone for the header (white text, at least 6:1), a light tint for the
/// reason card, and an icon so the meaning never rests on colour alone.
enum WorkStatus {
  none(
    'No task selected',
    AppColors.greyIcon,
    AppColors.greyFill,
    Icons.touch_app_outlined,
  ),
  checking(
    'Checking…',
    AppColors.greyIcon,
    AppColors.greyFill,
    Icons.hourglass_top_rounded,
  ),
  unknown(
    'Cannot check',
    AppColors.greyIcon,
    AppColors.greyFill,
    Icons.cloud_off_rounded,
  ),
  // The organizers' words: GO, DELAY, NO-GO.
  go('GO', AppColors.goIcon, AppColors.goFill, Icons.check_circle_rounded),

  /// GO, but a value comes close to its limit: orange, with a warning icon.
  caution(
    'GO',
    AppColors.delayIcon,
    AppColors.delayFill,
    Icons.warning_rounded,
  ),
  delay(
    'DELAY',
    AppColors.delayIcon,
    AppColors.delayFill,
    Icons.schedule_rounded,
  ),
  noGo(
    'NO-GO',
    AppColors.noGoIcon,
    AppColors.noGoFill,
    Icons.dangerous_rounded,
  );

  final String text;
  final Color color;
  final Color tint;
  final IconData icon;
  const WorkStatus(this.text, this.color, this.tint, this.icon);

  /// True for the verdicts the engine gives.
  bool get isVerdict =>
      this == go || this == caution || this == delay || this == noGo;

  /// GO → green; GO close to a limit, or DELAY → orange; NO-GO → red.
  static WorkStatus of(Assessment a) => switch (a.decision) {
    Decision.go => a.caution ? caution : go,
    Decision.delay => delay,
    Decision.noGo => noGo,
  };
}

/// The technician's Plan tab: status and next action on top (pinned), the
/// task form, then why, as short rows generated from the check.
class TechnicianPlanScreen extends StatefulWidget {
  const TechnicianPlanScreen({super.key});

  @override
  State<TechnicianPlanScreen> createState() => _TechnicianPlanScreenState();
}

class _TechnicianPlanScreenState extends State<TechnicianPlanScreen> {
  /// Remembered across restarts, so an interrupted technician comes back to
  /// their task instead of "No task selected".
  static const _taskKey = 'technician_task';

  /// A check faster than this keeps the previous verdict on screen (no grey
  /// flash); a slower one switches to "Checking…" so an old verdict is never
  /// shown next to new inputs for long.
  static const _checkingAfter = Duration(milliseconds: 300);

  String? _taskId; // null until the technician picks a task
  Assessment? _assessment;
  String _checkedLabel = ''; // what [_assessment] was checked for
  bool _checking = false;
  bool _slow = false; // the running check passed [_checkingAfter]
  Timer? _slowTimer;
  String? _error;
  int _run = 0; // ignores results from an older check
  Reason? _reason; // from [reasonEndpoint]; shown only when a server wrote it
  bool _synthetic = false;

  @override
  void initState() {
    super.initState();
    _restoreTask();
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  Future<void> _restoreTask() async {
    String? saved;
    try {
      saved = (await SharedPreferences.getInstance()).getString(_taskKey);
    } catch (_) {
      return; // no saved task: start empty
    }
    if (!mounted || saved == null) return;
    final known = context.read<AppState>().technicianTasks.any(
      (t) => t.id == saved,
    );
    if (!known) return;
    setState(() => _taskId = saved);
    _check();
  }

  Future<void> _chooseTask(String id) async {
    setState(() => _taskId = id);
    _check();
    try {
      await (await SharedPreferences.getInstance()).setString(_taskKey, id);
    } catch (_) {
      // Not remembered after a restart; the check itself still runs.
    }
  }

  WorkStatus get _status {
    if (_taskId == null) return WorkStatus.none;
    if (_checking && (_slow || _assessment == null)) return WorkStatus.checking;
    if (_assessment != null) return WorkStatus.of(_assessment!);
    return WorkStatus.unknown;
  }

  /// "Blade delamination repair · Thu 5 Feb, 08:00" for the form as it is now.
  String _formLabel(AppState app) {
    final task = _taskId == null ? null : app.rules.tasks[_taskId];
    final f = app.tech;
    final when =
        '${formatRelativeDay(f.day, app.clock.today)}, ${formatMinutes(f.startMinutes)}';
    return task == null ? when : '${task.label} · $when';
  }

  /// Runs the check again whenever the task, site, day or start time changes.
  Future<void> _check() async {
    if (_taskId == null) return;
    final app = context.read<AppState>();
    app.tech.taskId = _taskId!;
    final label = _formLabel(app);
    final run = ++_run;
    _slowTimer?.cancel();
    _slowTimer = Timer(_checkingAfter, () {
      if (mounted && run == _run && _checking) setState(() => _slow = true);
    });
    setState(() {
      _checking = true;
      _slow = false;
      _error = null;
    });
    try {
      final result = await app.checkTechnicianForm();
      if (!mounted || run != _run) return;
      final reason = await reasonEndpoint.reasonFor(result.assessment);
      if (!mounted || run != _run) return;
      setState(() {
        _assessment = result.assessment;
        _checkedLabel = label;
        _reason = reason;
        _synthetic = result.snapshot.synthetic;
      });
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _assessment = null;
        _checkedLabel = label;
        _synthetic = false;
        _error = describeCheckError(e);
      });
    } finally {
      if (mounted && run == _run) {
        _slowTimer?.cancel();
        setState(() {
          _checking = false;
          _slow = false;
        });
      }
    }
  }

  void _change(void Function() edit) {
    context.read<AppState>().update(edit);
    _check();
  }

  /// One button for the start: calendar on top, time below, in one dialog.
  Future<void> _pickStart(AppState app) async {
    final f = app.tech;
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
    _change(() {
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
    final days = app.pickerDays(app.siteById(app.tech.siteId));
    if (!days.contains(day)) return null;
    return (day: day, minutes: siteMinutes(start));
  }

  String get _action {
    final a = _assessment;
    return switch (_status) {
      WorkStatus.none => 'Choose a task below',
      WorkStatus.checking => 'Checking the forecast…',
      WorkStatus.unknown => 'Could not get the forecast',
      _ => actionLine(a!),
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final f = app.tech;
    final task = _taskId == null ? null : app.rules.tasks[_taskId];
    final status = _status;
    final suggested = _suggestedStart(app);

    // The context line names what the verdict is about. While a new check
    // runs it already names the new inputs, but the verdict is then grey.
    final contextLine = switch (status) {
      WorkStatus.none => '',
      WorkStatus.checking => _formLabel(app),
      _ => _checkedLabel,
    };

    final busy = _checking && (_slow || _assessment == null);
    final danger = status == WorkStatus.noGo && _assessment != null;

    final ({String label, IconData icon, VoidCallback? onTap})?
    primary = switch (status) {
      WorkStatus.unknown => (
        label: 'Try again',
        icon: Icons.refresh_rounded,
        onTap: _check,
      ),
      WorkStatus.noGo => (
        label: 'Find the next safe day',
        icon: Icons.event_available_rounded,
        onTap: _searching ? null : () => _findNextSafeDay(app),
      ),
      _ when suggested != null => (
        label:
            'Start at ${formatMinutes(suggested.minutes)}'
            '${suggested.day == f.day ? '' : ', ${formatRelativeDay(suggested.day, app.clock.today)}'}',
        icon: Icons.schedule_rounded,
        onTap: () => _change(() {
          f.day = suggested.day;
          f.startMinutes = suggested.minutes;
        }),
      ),
      _ => null,
    };

    return Scaffold(
      // The status card is painted last (on top) but read first: screen
      // readers announce the verdict before the form.
      body: Stack(
        children: [
          Semantics(
            sortKey: const OrdinalSortKey(1),
            child: Column(
              children: [
                _TopBar(
                  onSettings: () =>
                      Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute(
                          builder: (_) => const SettingsScreen(),
                        ),
                      ),
                  onLongPress: () => showDemoPanel(context),
                ),
                Expanded(
                  child: CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSizes.page,
                          0,
                          AppSizes.page,
                          // Room to scroll the last item up above the status card.
                          320,
                        ),
                        sliver: SliverList.list(
                          children: [
                            const SizedBox(height: 16),
                            InsetCard(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    12,
                                    16,
                                    8,
                                  ),
                                  child: DropdownMenu<String>(
                                    key: const ValueKey('task-dropdown'),
                                    initialSelection: _taskId,
                                    hintText: 'Select a task',
                                    label: const Text('Task'),
                                    expandedInsets: EdgeInsets.zero,
                                    textStyle: AppText.body,
                                    dropdownMenuEntries: [
                                      for (final t in app.technicianTasks)
                                        DropdownMenuEntry(
                                          value: t.id,
                                          label: t.label,
                                          labelWidget: _TaskEntry(
                                            t.label,
                                            needsText(t),
                                          ),
                                        ),
                                    ],
                                    onSelected: (id) {
                                      if (id != null) _chooseTask(id);
                                    },
                                  ),
                                ),
                                FormRow(
                                  'Site',
                                  trailing: SiteMenu(
                                    siteId: f.siteId,
                                    onChanged: (id) =>
                                        _change(() => app.changeSite(id)),
                                  ),
                                ),
                                FormRow(
                                  'Start',
                                  detail: 'Local time',
                                  trailing: PickerPill(
                                    key: const ValueKey('start-picker'),
                                    '${formatRelativeDay(f.day, app.clock.today)}, ${formatMinutes(f.startMinutes)}',
                                    onTap: () => _pickStart(app),
                                  ),
                                ),
                                // Small action under the start: the task as
                                // a calendar event (.ics).
                                Align(
                                  alignment: Alignment.center,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      0,
                                      8,
                                      4,
                                    ),
                                    child: TextButton.icon(
                                      key: const ValueKey('export-calendar'),
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppColors.text,
                                        minimumSize: const Size(
                                          0,
                                          AppSizes.touch,
                                        ),
                                        textStyle: AppText.subhead.copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      onPressed: task == null
                                          ? null
                                          : () => _exportCalendar(app),
                                      icon: const Icon(
                                        Icons.event_outlined,
                                        size: 20,
                                      ),
                                      label: const Text('Add to calendar'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (task != null) SectionFooter(needsText(task)),
                            // Nothing to explain until a task is chosen.
                            if (status != WorkStatus.none) ...[
                              const SizedBox(height: 16),
                              _ReasonCard(
                                key: const ValueKey('reason-card'),
                                status: status,
                                assessment: status.isVerdict
                                    ? _assessment
                                    : null,
                                serverText:
                                    _reason?.source == ReasonSource.endpoint
                                    ? _reason!.text
                                    : null,
                                message: switch (status) {
                                  WorkStatus.checking =>
                                    'Checking the forecast for ${_formLabel(app)}…',
                                  WorkStatus.unknown =>
                                    _error ?? 'The check did not finish.',
                                  _ => null,
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Floats at the bottom like Signal's donation sheet, over the
          // scrolling content, but it cannot be swiped away or closed.
          // Hidden until a task is chosen: there is nothing to judge yet.
          if (status != WorkStatus.none)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Semantics(
                sortKey: const OrdinalSortKey(0),
                child: _StatusSheet(
                  status: status,
                  action: _action,
                  context: contextLine,
                  busy: busy || _searching,
                  buttonLabel: primary?.label,
                  buttonIcon: primary?.icon ?? Icons.schedule_rounded,
                  onButton: primary?.onTap,
                  secondaryLabel: danger ? 'Tell ${app.managerName}' : null,
                  onSecondary: danger ? () => _tellManager(app) : null,
                  onExplain: () => showVerdictHelp(context),
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool _searching = false;

  /// The task as a calendar file: the work slot from the check (Go: the
  /// planned slot; Delay: the later safe slot), at the chosen site, with the
  /// verdict and reasons as at export time.
  Future<void> _exportCalendar(AppState app) async {
    final task = _taskId == null ? null : app.rules.tasks[_taskId];
    if (task == null) return;
    final f = app.tech;
    final site = app.siteById(f.siteId);
    // Only use the verdict if it was checked for the inputs shown now.
    final a = _assessment != null && _checkedLabel == _formLabel(app)
        ? _assessment
        : null;
    final need = task.window ?? const Duration(hours: 8);
    final slot = a?.workSlot;
    final start = slot?.start ?? siteTimeToUtc(f.day, f.startMinutes);
    final end = slot?.end ?? start.add(need);
    final danger = a?.decision == Decision.noGo;

    final details = <String>[
      'Work slot: ${formatDayTime(start)}–${formatClock(end)} (local time at the site)',
      'Site: ${site.label} (${site.lat.toStringAsFixed(4)}, ${site.lon.toStringAsFixed(4)})',
      if (a != null)
        'WeDriGo at export: ${WorkStatus.of(a).text}. ${actionLine(a)}',
      if (a != null) ...reasonRows(a).map((r) => '- $r'),
      needsText(task),
    ];
    final ics = buildIcs(
      uid: '${task.id}-${icsTime(start)}-${site.id}@wedrigo',
      start: start,
      end: end,
      now: app.clock.now,
      summary: danger ? '${task.label} (NO-GO: no safe window)' : task.label,
      location: site.label,
      geo: (lat: site.lat, lon: site.lon),
      description: details.join('\n'),
    );
    final day = icsTime(start).substring(0, 8);
    final ok = await saveTextFile(
      'wedrigo-${task.id}-$day.ics',
      ics,
      'text/calendar',
    );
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
        showToast(
          context,
          'No safe slot in the next days between 07:00 and 19:00.',
        );
        return;
      }
      _change(() {
        app.tech.day = siteDay(slot.start);
        app.tech.startMinutes = siteMinutes(slot.start);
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
    if (mounted)
      showToast(context, 'SMS sent to ${app.managerName} (simulated).');
  }
}

/// The "why" under the form: short rows (hazard, next safe window, close
/// margins) tinted with the verdict's hue. Plain card for checking and errors.
class _ReasonCard extends StatelessWidget {
  final WorkStatus status;
  final Assessment? assessment;
  final String? serverText;
  final String? message;
  final VoidCallback? onRetry;
  final String? suggestedLabel;
  final VoidCallback? onUseSuggested;

  const _ReasonCard({
    super.key,
    required this.status,
    this.assessment,
    this.serverText,
    this.message,
    this.onRetry,
    this.suggestedLabel,
    this.onUseSuggested,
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
      if (onRetry != null) {
        children.add(const SizedBox(height: 12));
        children.add(
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              key: const ValueKey('retry-button'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ),
        );
      }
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
          _Row(
            rows[i],
            color: _rowColor(rows[i].kind, status),
            icon: _rowIcon(rows[i].kind),
          ),
        );
      }
      if (onUseSuggested != null && suggestedLabel != null) {
        children.add(const SizedBox(height: 16));
        children.add(
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const ValueKey('use-suggested'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.text,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(AppSizes.touch),
                textStyle: AppText.headline.copyWith(
                  fontFeatures: tabularFigures,
                ),
              ),
              onPressed: onUseSuggested,
              icon: const Icon(Icons.schedule_rounded),
              label: Text(suggestedLabel!),
            ),
          ),
        );
      }
    }

    return AnimatedContainer(
      duration: reduce ? Duration.zero : const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        // White like the form card: the status card below is the one
        // coloured block; here colour marks only the facts.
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

/// One reason row: icon, a short fact, and a quieter detail line.
/// [text] with its [part] marked like a highlighter in [highlight] (the value
/// that breaks or nears a limit), in bold black so it stays readable in
/// glare. Plain text when there is nothing to emphasise.
Widget _emphasised(
  String text,
  String? part,
  TextStyle style,
  Color highlight,
) {
  final at = part == null ? -1 : text.indexOf(part);
  if (at < 0) return Text(text, style: style);
  return Text.rich(
    TextSpan(
      style: style,
      children: [
        TextSpan(text: text.substring(0, at)),
        TextSpan(
          text: part,
          style: TextStyle(
            color: AppColors.text,
            fontWeight: FontWeight.w800,
            backgroundColor: highlight,
          ),
        ),
        TextSpan(text: text.substring(at + part!.length)),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  final ReasonRow row;
  final Color color;
  final IconData icon;

  const _Row(this.row, {required this.color, required this.icon});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 22, color: color),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _emphasised(
              row.title,
              row.emphasis,
              AppText.headline.copyWith(
                height: 1.3,
                fontFeatures: tabularFigures,
              ),
              switch (row.kind) {
                ReasonKind.hazard => AppColors.noGoFill,
                ReasonKind.watch => AppColors.delayFill,
                _ => AppColors.goFill,
              },
            ),
            if (row.detail != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  row.detail!,
                  style: AppText.subhead.copyWith(
                    height: 1.35,
                    fontFeatures: tabularFigures,
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

class _TaskEntry extends StatelessWidget {
  final String label;
  final String detail;
  const _TaskEntry(this.label, this.detail);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: AppText.body),
      Text(detail, style: AppText.caption),
    ],
  );
}

/// Top bar, like Signal: your avatar on the left (opens your settings), the
/// app name, and a three-dot menu on the right.
class _TopBar extends StatelessWidget {
  final VoidCallback onSettings;
  final VoidCallback onLongPress;

  const _TopBar({required this.onSettings, required this.onLongPress});

  /// "Alex Test" -> "AT", "Alex" -> "A".
  static String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    final first = parts.first.characters.first;
    final last = parts.length > 1 ? parts.last.characters.first : '';
    return (first + last).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final name = context.select<AppState, String>((a) => a.profile?.name ?? '');
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSizes.page - 4,
          4,
          AppSizes.page - 8,
          4,
        ),
        child: Row(
          children: [
            // Your picture: initials on a coloured circle (no photo yet).
            Tooltip(
              message: 'Your settings',
              child: InkResponse(
                key: const ValueKey('avatar'),
                onTap: onSettings,
                radius: 26,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: CircleAvatar(
                    radius: 20,
                    // Neutral: green, amber and red mean status only.
                    backgroundColor: AppColors.tabBar,
                    foregroundColor: AppColors.text,
                    child: Text(
                      _initials(name),
                      style: AppText.callout.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppColors.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Text('WeDriGo', style: AppText.title3),
            const Spacer(),
            PopupMenuButton<String>(
              key: const ValueKey('more-menu'),
              tooltip: 'More',
              icon: const Icon(Icons.more_vert, color: AppColors.text),
              color: AppColors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              onSelected: (v) => v == 'settings' ? onSettings() : onLongPress(),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'settings',
                  child: Text('Settings', style: AppText.body),
                ),
                PopupMenuItem(
                  value: 'demo',
                  child: Text('Demo controls', style: AppText.body),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The status, as a card fixed at the bottom of the screen (styled like
/// Signal's donation sheet: a big icon, a centred heading, a line of text and
/// one big button), tinted with the status. It cannot be dismissed.
///
/// Reading order: verdict, then what to do (action line), then what it is
/// about (task, day and time), then the one action, if any.
///
/// Motion: the verdict is the one authored moment. The content cross-fades
/// with a short rise when it changes. With reduced motion it is an instant
/// cut; the progress line stays.
class _StatusSheet extends StatelessWidget {
  final WorkStatus status;
  final String action;
  final String context;
  final bool busy;
  final String? buttonLabel;
  final IconData buttonIcon;

  /// Null keeps the button visible but disabled (e.g. while searching).
  final VoidCallback? onButton;

  /// A quieter second action under the button (NO-GO: tell the manager).
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// Tapping the card explains the three verdicts.
  final VoidCallback onExplain;

  const _StatusSheet({
    required this.status,
    required this.action,
    required this.context,
    required this.busy,
    required this.buttonLabel,
    required this.buttonIcon,
    required this.onButton,
    required this.onExplain,
    this.secondaryLabel,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext buildContext) {
    final reduceMotion = MediaQuery.disableAnimationsOf(buildContext);
    final swapDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 280);
    final hasButton = buttonLabel != null;
    // Floating card: tinted with the status, rounded on all sides, with a
    // small gap above the tab bar.
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
      child: AnimatedContainer(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        key: const ValueKey('status-sheet'),
        clipBehavior: Clip.antiAlias,
        // Solid status colour right up to a clear black outline: no
        // transparency, fade or blur.
        decoration: BoxDecoration(
          color: status.tint,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: AppColors.text, width: 2),
        ),
        child: Stack(
          children: [
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: const ValueKey('status-card-tap'),
                onTap: onExplain,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                  child: Semantics(
                    liveRegion: true,
                    hint: 'Tap to see what the verdicts mean',
                    label: '${status.text}. $action',
                    child: AnimatedSwitcher(
                      duration: swapDuration,
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.topLeft,
                        children: [...previous, ?current],
                      ),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: reduceMotion
                            ? child
                            : SlideTransition(
                                position: Tween(
                                  begin: const Offset(0, 0.06),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: child,
                              ),
                      ),
                      child: Column(
                        key: ValueKey('${status.name}|$action|$buttonLabel'),
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The status icon in a white circle, left of the
                          // verdict.
                          Row(
                            children: [
                              Container(
                                width: 56,
                                height: 56,
                                decoration: const BoxDecoration(
                                  color: AppColors.card,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  status.icon,
                                  size: 34,
                                  color: status.color,
                                ),
                              ),
                              const SizedBox(width: 14),
                              // Right padding keeps clear of the info icon.
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 20),
                                  child: _Verdict(status),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            action,
                            key: const ValueKey('action-line'),
                            style: AppText.headline.copyWith(
                              height: 1.25,
                              fontFeatures: tabularFigures,
                            ),
                          ),
                          if (context.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              context,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.footnote.copyWith(
                                // Black, not grey: grey is only 4.3:1 on red.
                                color: AppColors.text,
                                fontWeight: FontWeight.w500,
                                fontFeatures: tabularFigures,
                              ),
                            ),
                          ],
                          if (hasButton) ...[
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              key: ValueKey(switch (status) {
                                WorkStatus.unknown => 'retry-button',
                                WorkStatus.noGo => 'next-safe-day',
                                _ => 'use-suggested',
                              }),
                              style: FilledButton.styleFrom(
                                // Black: readable on every fill in glare.
                                backgroundColor: AppColors.text,
                                foregroundColor: Colors.white,
                                disabledBackgroundColor: AppColors.text
                                    .withValues(alpha: 0.5),
                                disabledForegroundColor: Colors.white,
                                minimumSize: const Size.fromHeight(
                                  AppSizes.buttonHeight,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppSizes.buttonRadius,
                                  ),
                                ),
                                textStyle: AppText.headline.copyWith(
                                  fontFeatures: tabularFigures,
                                ),
                              ),
                              onPressed: onButton,
                              icon: Icon(buttonIcon),
                              label: Text(buttonLabel!),
                            ),
                          ],
                          if (secondaryLabel != null &&
                              onSecondary != null) ...[
                            const SizedBox(height: 4),
                            TextButton.icon(
                              key: const ValueKey('tell-manager'),
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.text,
                                minimumSize: const Size.fromHeight(
                                  AppSizes.touch,
                                ),
                                textStyle: AppText.headline,
                              ),
                              onPressed: onSecondary,
                              icon: const Icon(Icons.sms_outlined),
                              label: Text(secondaryLabel!),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // A small cue that the card can be tapped for an explanation.
            Positioned(
              top: 14,
              right: 14,
              child: ExcludeSemantics(
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 22,
                  color: AppColors.text,
                ),
              ),
            ),
            // Line along the top edge while a slow check runs; it only exists
            // while busy, so nothing animates when idle.
            if (busy)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: LinearProgressIndicator(
                  key: const ValueKey('checking-progress'),
                  minHeight: 4,
                  color: AppColors.text,
                  backgroundColor: AppColors.text.withValues(alpha: 0.2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Explains the three verdicts, one line each. Opened by tapping the status
/// card.
Future<void> showVerdictHelp(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      // Grows with long text or large system font, and scrolls when needed.
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('What the verdicts mean', style: AppText.title3),
                const SizedBox(height: 16),
                for (final (s, text) in [
                  (
                    WorkStatus.go,
                    'Every weather limit holds for the whole task.',
                  ),
                  (
                    WorkStatus.caution,
                    'Every limit holds, but a value comes close to it. Watch the marked value.',
                  ),
                  (
                    WorkStatus.delay,
                    'Not at the planned time. Start at the time shown, when every limit holds.',
                  ),
                  (
                    WorkStatus.noGo,
                    'No safe window for this task in the next 24 hours.',
                  ),
                ]) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(s.icon, size: 28, color: s.color),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.text, style: AppText.headline),
                            const SizedBox(height: 2),
                            Text(
                              text,
                              style: AppText.subhead.copyWith(height: 1.35),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
              ],
            ),
          ),
        ),
      ),
    );

/// The verdict as the sheet's heading, sized to fit one line on a narrow phone.
class _Verdict extends StatelessWidget {
  final WorkStatus status;
  const _Verdict(this.status);

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(
      status.text,
      key: const ValueKey('status-text'),
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        height: 1.1,
        // Black on the vivid fill: the most readable pairing in glare.
        color: AppColors.text,
      ),
    ),
  );
}
