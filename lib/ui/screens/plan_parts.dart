// Building blocks shared by the technician's and the manager's Plan tab, so
// both look and behave the same: top bar, select/describe switch, task list,
// status sheet pinned at the bottom, and the automatic check.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../ai/ai_tasks.dart';
import '../../ai/interfaces.dart';
import '../../ai/voice.dart';
import 'assistant_screen.dart';
import 'scenario_screens.dart';
import '../../core/engine.dart';
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import '../../core/format.dart';
import '../../core/reason_rows.dart';
import '../../core/rules.dart';
import '../../core/weather.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/segmented_control.dart';
import '../widgets/task_style.dart';
import 'people_screen.dart';
import 'plan_screen.dart' show FormRow, SiteMenu;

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
  caution('GO', AppColors.delayIcon, AppColors.delayFill, Icons.warning_rounded),
  delay('DELAY', AppColors.delayIcon, AppColors.delayFill, Icons.schedule_rounded),
  noGo('NO-GO', AppColors.noGoIcon, AppColors.noGoFill, Icons.dangerous_rounded);

  final String text;
  final Color color;
  final Color tint;
  final IconData icon;
  const WorkStatus(this.text, this.color, this.tint, this.icon);

  /// True for the verdicts the engine gives.
  bool get isVerdict => this == go || this == caution || this == delay || this == noGo;

  /// GO → green; GO close to a limit, or DELAY → orange; NO-GO → red.
  static WorkStatus of(Assessment a) => switch (a.decision) {
    Decision.go => a.caution ? caution : go,
    Decision.delay => delay,
    Decision.noGo => noGo,
  };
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

class ReasonRowView extends StatelessWidget {
  final ReasonRow row;
  final Color color;
  final IconData icon;

  const ReasonRowView(this.row, {super.key, required this.color, required this.icon});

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

/// Picks one of the organisers' 12 scenarios and fills the Plan form with
/// it (role, site, task, first day). The Plan tab then checks it.
Future<void> openScenarios(BuildContext context) async {
  final app = context.read<AppState>();
  final s = await showScenarioSheet(context, app.scenarios);
  if (s == null) return;
  await app.applyScenario(s);
}

/// Top bar, like Signal: your avatar on the left (opens your settings), the
/// app name, and a three-dot menu on the right.
class PlanTopBar extends StatelessWidget {
  final VoidCallback onSettings;
  final VoidCallback onLongPress;

  const PlanTopBar({super.key, required this.onSettings, required this.onLongPress});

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
    // Demo controls sit in the menu only in developer mode, so the pitch
    // shows a clean menu. A long press on the title always opens them.
    final dev = context.select<AppState, bool>((a) => a.developerMode);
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
            GestureDetector(
              key: const ValueKey('app-title'),
              onLongPress: onLongPress,
              child: Row(
                children: [
                  // The app icon as a small logo next to the name.
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: Image.asset('assets/icon.png', width: 28, height: 28),
                  ),
                  const SizedBox(width: 8),
                  Text(t('WeDriGo'), style: AppText.title3),
                ],
              ),
            ),
            const Spacer(),
            PopupMenuButton<String>(
              key: const ValueKey('more-menu'),
              tooltip: t('More'),
              icon: const Icon(Icons.more_vert, color: AppColors.text),
              color: AppColors.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              onSelected: (v) => switch (v) {
                'settings' => onSettings(),
                'people' => Navigator.of(context, rootNavigator: true)
                    .push(MaterialPageRoute<void>(builder: (_) => const PeopleScreen())),
                'language' => showLanguagePicker(context),
                'scenarios' => openScenarios(context),
                'assistant' => Navigator.of(context, rootNavigator: true)
                    .push(MaterialPageRoute<void>(builder: (_) => const AssistantScreen())),
                _ => onLongPress(),
              },
              // Settings is the avatar on the left; not repeated here.
              itemBuilder: (_) => [
                PopupMenuItem(value: 'people', child: Text(t('People'), style: AppText.body)),
                PopupMenuItem(value: 'language', child: Text(t('Language'), style: AppText.body)),
                PopupMenuItem(value: 'scenarios', child: Text(t('Organiser scenarios'), style: AppText.body)),
                PopupMenuItem(value: 'assistant', child: Text(t('Offline assistant'), style: AppText.body)),
                if (dev)
                  PopupMenuItem(
                    value: 'demo',
                    child: Text(t('Demo controls'), style: AppText.body),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The language list from the ⋮ menu: the phone's language (default) or
/// one of [appLanguages]. The whole app switches.
Future<void> showLanguagePicker(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppColors.card,
      showDragHandle: true,
      builder: (sheetContext) {
        final app = sheetContext.watch<AppState>();
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(t('Language'), style: AppText.title3),
              ),
              for (final code in ['phone', ...appLanguages.keys])
                ListTile(
                  key: ValueKey('language-$code'),
                  title: Text(
                    code == 'phone'
                        ? '${t('Phone language')} (${appLanguages[AppState.phoneLanguage]})'
                        : appLanguages[code]!,
                    style: AppText.body,
                  ),
                  trailing: code == app.languageChoice ? const Icon(Icons.check, color: AppColors.accent) : null,
                  onTap: () {
                    app.setLanguage(code);
                    Navigator.of(sheetContext).pop();
                  },
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Text(
                  t('Times and Go, Delay, No-Go stay as checked.'),
                  style: AppText.footnote,
                ),
              ),
            ],
          ),
        );
      },
    );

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
class StatusSheet extends StatelessWidget {
  final WorkStatus status;
  final String action;
  final String context;
  final bool busy;
  final String? buttonLabel;
  final IconData buttonIcon;

  /// Test key of the button, e.g. 'retry-button'.
  final String buttonKey;

  /// Null keeps the button visible but disabled (e.g. while searching).
  final VoidCallback? onButton;

  /// A quieter second action under the button (NO-GO: tell the manager).
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final IconData secondaryIcon;

  /// Tapping the card explains the three verdicts.
  final VoidCallback onExplain;

  /// The heading; the status's own text when null (the manager's
  /// "Best day: Tue 3 Feb").
  final String? title;

  const StatusSheet({
    super.key,
    required this.status,
    required this.action,
    required this.context,
    required this.busy,
    required this.buttonLabel,
    required this.buttonIcon,
    this.buttonKey = 'primary-button',
    required this.onButton,
    required this.onExplain,
    this.secondaryLabel,
    this.onSecondary,
    this.secondaryIcon = Icons.sms_outlined,
    this.title,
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
                    label: '${title ?? status.text}. $action',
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
                        key: ValueKey('${status.name}|$title|$action|$buttonLabel'),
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
                                  child: _Verdict(status, title ?? status.text),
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
                              key: ValueKey(buttonKey),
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
                              key: const ValueKey('secondary-button'),
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.text,
                                minimumSize: const Size.fromHeight(
                                  AppSizes.touch,
                                ),
                                textStyle: AppText.headline,
                              ),
                              onPressed: onSecondary,
                              icon: Icon(secondaryIcon),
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
Future<void> showVerdictHelp(BuildContext context, {bool manager = false}) =>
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
                Text(t('What the verdicts mean'), style: AppText.title3),
                const SizedBox(height: 16),
                for (final (s, text) in [
                  (
                    WorkStatus.go,
                    manager
                        ? 'Every weather limit holds for the whole task on the best day.'
                        : 'Every weather limit holds for the whole task.',
                  ),
                  (
                    WorkStatus.caution,
                    manager
                        ? 'Still a Go: every limit holds, but a value comes within 10 % of it. The day names which one.'
                        : 'Every limit holds, but a value comes close to it. Watch the marked value.',
                  ),
                  (
                    WorkStatus.delay,
                    manager
                        ? 'Not from the start of working hours, but a safe window opens later that day. Its times are shown.'
                        : 'Not at the planned time. Start at the time shown, when every limit holds.',
                  ),
                  (
                    WorkStatus.noGo,
                    manager
                        ? 'No safe window for this task on any of the $managerDays days.'
                        : 'No safe window for this task in the next 24 hours.',
                  ),
                ]) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // The manager's week shows a close Go in green.
                      () {
                        final shown = manager && s == WorkStatus.caution ? WorkStatus.go : s;
                        return Icon(shown.icon, size: 28, color: shown.color);
                      }(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s == WorkStatus.caution ? 'GO, close to a limit' : s.text, style: AppText.headline),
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
                if (manager)
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const SizedBox(width: 28, child: Center(child: StatusDot(AppColors.warning, size: 12))),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        t('Yellow dot: a limit breaks within 4 hours after the work. The day stays a Go, '
                            'but the work must end on time.'),
                        style: AppText.subhead,
                      ),
                    ),
                  ]),
                const SizedBox(height: 8),
                const Text(
                  'WeDriGo recommends. A person makes the final call.',
                  style: AppText.footnote,
                ),
              ],
            ),
          ),
        ),
      ),
    );

/// The verdict as the sheet's heading, sized to fit one line on a narrow phone.
class _Verdict extends StatelessWidget {
  final WorkStatus status;
  final String text;
  const _Verdict(this.status, this.text);

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(
      text,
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

/// The line under the status for anything that is not a fresh live forecast:
/// synthetic data must be labelled (CLAUDE.md §15), an offline copy shows
/// its age. Null for a fresh forecast, so nothing is shown.
String? sourceNote(ForecastSnapshot? s) {
  if (s == null) return null;
  // Synthetic data is labelled in the site name ("FAKE test site (synthetic
  // data)"); a second line was removed on request.
  if (s.synthetic) return null;
  if (s.bundled) return t('Bundled demo forecast, not live.');
  if (s.fromCache) return t('Offline copy from {time}.', {'time': formatDayTime(s.fetchedAt)});
  return null;
}

/// "3 h", or "All day" for a task that needs the whole working period.
String windowText(TaskRule t) => t.window == null ? 'All day' : formatDuration(t.window!);

/// Runs the Plan check again whenever the form or role changes, keeps the
/// last answer on screen for fast checks, and ignores answers from older
/// checks. [R] is what one check returns.
mixin AutoCheck<W extends StatefulWidget, R> on State<W> {
  /// A check faster than this keeps the previous answer on screen (no grey
  /// flash); a slower one shows "Checking…" so an old answer is never shown
  /// next to new inputs for long.
  static const _checkingAfter = Duration(milliseconds: 300);

  R? result;
  String checkedLabel = ''; // what [result] was checked for
  bool checking = false;
  bool _slow = false;
  String? error;
  Timer? _slowTimer;
  int _run = 0;
  String _key = '';

  /// One check of the current form. Only called while a task is picked.
  Future<R> runCheck(AppState app);

  /// What the form asks, e.g. "Crane operation · Tomorrow, 08:00".
  String formLabel(AppState app);

  /// True while a check runs long enough (or with nothing to show) to grey out.
  bool get busy => checking && (_slow || result == null);

  /// Call from build: starts a check after the frame when the form changed.
  void watchForm(AppState app) {
    // Phone data on or off changes where the forecast comes from: check again
    // (a "Cannot check" clears itself once the signal is back).
    final key = '${app.role.name}|${app.form.key}|$phoneDataOff';
    if (key == _key) return;
    _key = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) check();
    });
  }

  Future<void> check() async {
    final app = context.read<AppState>();
    final run = ++_run;
    _slowTimer?.cancel();
    if (app.planTask == null) {
      setState(() {
        result = null;
        checking = false;
        error = null;
      });
      return;
    }
    final label = formLabel(app);
    _slowTimer = Timer(_checkingAfter, () {
      if (mounted && run == _run && checking) setState(() => _slow = true);
    });
    setState(() {
      checking = true;
      _slow = false;
      error = null;
    });
    try {
      final r = await runCheck(app);
      if (!mounted || run != _run) return;
      setState(() {
        result = r;
        checkedLabel = label;
      });
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        result = null;
        checkedLabel = label;
        error = describeCheckError(e);
      });
    } finally {
      if (mounted && run == _run) {
        _slowTimer?.cancel();
        setState(() {
          checking = false;
          _slow = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }
}

/// The Plan tab's layout for both roles: top bar, the Select/Describe
/// switch, the form (or the describe mock), [below] it, and the status card
/// floating at the bottom. The card is painted last but read first.
class PlanPage extends StatelessWidget {
  /// The date row of the select view (start for the technician, first day
  /// for the manager).
  final Widget whenRow;
  final List<Widget> below;

  /// Null hides the card (no task picked yet).
  final StatusSheet? sheet;

  /// Pinned under the list in the select view, e.g. the Check button.
  final Widget? bottom;

  /// Above the Select/Describe switch, e.g. requests from technicians.
  final List<Widget> above;

  const PlanPage({
    super.key,
    required this.whenRow,
    required this.below,
    required this.sheet,
    this.bottom,
    this.above = const [],
  });

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final select = app.inputMode == PlanInputMode.select;
    return Scaffold(
      body: Stack(
        children: [
          Semantics(
            sortKey: const OrdinalSortKey(1),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    // Room to scroll the last item up above the status card.
                    padding: EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, select && sheet != null ? 320 : 24),
                    children: [
                      ...above,
                      SegmentedControl<PlanInputMode>(
                        key: const ValueKey('input-mode'),
                        values: PlanInputMode.values,
                        label: (m) => m.label,
                        selected: app.inputMode,
                        onChanged: app.setInputMode,
                      ),
                      const SizedBox(height: 12),
                      if (select) ...[
                        InsetCard(children: [
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
                            child: TaskDropdown(),
                          ),
                          FormRow('Site', trailing: SiteMenu(siteId: app.form.siteId, onChanged: app.changeSite)),
                          whenRow,
                        ]),
                        ...below,
                      ] else
                        const DescribeView(),
                    ],
                  ),
                ),
                if (select && bottom != null) bottom!,
              ],
            ),
          ),
          // Only with the form in view: in Describe nothing is decided yet.
          if (select && sheet != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Semantics(sortKey: const OrdinalSortKey(0), child: sheet!),
            ),
        ],
      ),
    );
  }
}

/// One list with every task this role can check. The manager's list holds
/// all six: one task is checked at a time, whoever does it.
class TaskDropdown extends StatelessWidget {
  const TaskDropdown({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return DropdownMenu<String>(
      key: const ValueKey('task-dropdown'),
      initialSelection: app.planTask?.id,
      hintText: t('Select a task'),
      label: Text(t('Task')),
      expandedInsets: EdgeInsets.zero,
      textStyle: AppText.body,
      dropdownMenuEntries: [
        for (final t in app.planTasks)
          DropdownMenuEntry(
            value: t.id,
            label: t.label,
            // The task's colour and code, as on the Schedule tab.
            leadingIcon: _TaskSwatch(t),
            // How long the weather must hold: the one fact that tells the
            // tasks apart when picking.
            // For the manager, also whose job it is: the list mixes both.
            trailingIcon: Text(
              app.role == Role.manager
                  ? '${t.role == Role.manager ? 'Site' : 'Technician'} · ${windowText(t)}'
                  : windowText(t),
              style: AppText.footnote,
            ),
          ),
      ],
      onSelected: (id) {
        if (id != null) app.chooseTask(id);
      },
    );
  }
}

/// The task's colour and two-letter code, with who does it: "Site" for the
/// manager's own tasks, "Tech" for technician tasks.
class _TaskSwatch extends StatelessWidget {
  final TaskRule task;
  const _TaskSwatch(this.task);

  @override
  Widget build(BuildContext context) {
    final style = TaskStyle.of(task.id, task.label);
    return Container(
      width: 30,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: style.color, borderRadius: BorderRadius.circular(6)),
      child: Text(
        style.code,
        style: AppText.caption.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// The Describe view: type or speak the task, see what was understood, then
/// "Use these details" fills the same form the Select view shows. The rules
/// ([RuleFormFiller]) read it while typing; after speaking (or "Understand
/// with AI") the AI reads it, checked against the real sites and tasks.
class DescribeView extends StatefulWidget {
  const DescribeView({super.key});

  @override
  State<DescribeView> createState() => _DescribeViewState();
}

class _DescribeViewState extends State<DescribeView> {
  static const FormFiller _filler = RuleFormFiller();
  late final TextEditingController _text;
  final _mic = VoiceInput();
  bool _listening = false;
  bool _thinking = false;

  /// The AI's reading, and the text it read. Used while the text is unchanged.
  FormGuess? _aiGuess;
  String _aiFor = '';

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: context.read<AppState>().describeText)
      ..addListener(() {
        context.read<AppState>().describeText = _text.text;
        setState(() {});
      });
  }

  @override
  void dispose() {
    _mic.dispose();
    _text.dispose();
    super.dispose();
  }

  /// The AI reads the text (on the phone, or Groq in the test build).
  Future<void> _understandWithAi(AppState app) async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    setState(() => _thinking = true);
    final g = await GemmaFormFiller(app.ai).fill(text, rules: app.rules, today: app.clock.today, role: app.role);
    if (!mounted) return;
    setState(() {
      _aiGuess = g;
      _aiFor = _text.text;
      _thinking = false;
    });
  }

  /// Tap to start, tap to stop (30 s at most). The speech becomes text.
  Future<void> _listen(AppState app) async {
    if (_listening) {
      final pcm = await _mic.stopRecording();
      setState(() {
        _listening = false;
        _thinking = true;
      });
      final text = await app.ai.transcribe(pcm);
      if (!mounted) return;
      if (text == null) {
        setState(() => _thinking = false);
        showToast(context, t('Nothing heard. Try again or type.'));
        return;
      }
      _text.text = text;
      await _understandWithAi(app);
      return;
    }
    if (!await VoiceInput.askPermission(context)) return;
    final ok = await _mic.startRecording(onLimit: () => _listen(app));
    if (mounted) setState(() => _listening = ok);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final g = _aiGuess != null && _aiFor == _text.text
        ? _aiGuess!
        : _filler.fill(_text.text, rules: app.rules, today: app.clock.today, role: app.role);
    final f = app.form;
    final manager = app.role == Role.manager;
    // What "Use these details" gives: the form, with what was understood.
    final taskId = g.taskId ?? app.planTask?.id;
    final day = g.day ?? f.day;
    final minutes = g.startMinutes ?? f.startMinutes;
    final understood = g.siteId != null || g.taskId != null || g.day != null || g.startMinutes != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InsetCard(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              key: const ValueKey('describe-field'),
              controller: _text,
              minLines: 2,
              maxLines: 4,
              style: AppText.title3,
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: manager ? 'Crane lift at Suderdeich from Monday' : 'Blade repair tomorrow at 8',
                hintStyle: AppText.title3.copyWith(color: AppColors.secondary),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 20),
        Center(
          child: Semantics(
            button: true,
            label: 'Speak',
            child: InkResponse(
              key: const ValueKey('mic-button'),
              onTap: _thinking ? null : () => _listen(app),
              radius: 48,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: _listening ? AppColors.text : AppColors.fill,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  _listening ? Icons.graphic_eq_rounded : Icons.mic_none_rounded,
                  size: 38,
                  color: _listening ? Colors.white : AppColors.text,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _listening
              ? t('Listening… tap to stop')
              : _thinking
                  ? t('Understanding…')
                  : t('Tap to speak'),
          textAlign: TextAlign.center,
          style: AppText.footnote,
        ),
        if (app.ai.available && _text.text.trim().isNotEmpty && _aiFor != _text.text && !_thinking)
          TextButton(
            onPressed: () => _understandWithAi(app),
            child: Text(t('Understand with AI'), style: AppText.headline.copyWith(color: AppColors.accent)),
          ),
        const SectionHeader('We understood'),
        InsetCard(children: [
          ListRow(title: 'Task', value: taskId == null ? '–' : app.rules.tasks[taskId]!.label),
          ListRow(title: 'Site', value: app.siteById(g.siteId ?? f.siteId).label.split(' (').first),
          ListRow(
            title: manager ? 'From' : 'Start',
            value: manager
                ? formatRelativeDay(day, app.clock.today)
                : '${formatRelativeDay(day, app.clock.today)}, ${formatMinutes(minutes)}',
          ),
        ]),
        const SizedBox(height: 20),
        FilledButton(
          key: const ValueKey('use-details'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.text,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(AppSizes.buttonHeight),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSizes.buttonRadius)),
            textStyle: AppText.headline,
          ),
          onPressed: understood
              ? () {
                  app.applyDescription(g);
                  app.setInputMode(PlanInputMode.select);
                }
              : null,
          child: Text(t('Use these details')),
        ),
      ],
    );
  }
}

/// One small grey line under a card, for the few facts that must be said
/// (synthetic or offline data).
class SectionNote extends StatelessWidget {
  final String text;
  const SectionNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(text, style: AppText.footnote),
      );
}
