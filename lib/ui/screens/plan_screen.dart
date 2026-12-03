import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/config.dart';
import '../../core/format.dart';
import '../../core/rules.dart';
import '../../core/weather.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/segmented_control.dart';
import '../widgets/sheets.dart';
import 'demo_panel.dart';
import 'describe_sheet.dart';
import 'profile_screen.dart';
import 'result_screen.dart';
import 'scenario_screens.dart';
import 'week_planner_screens.dart';
import 'week_screen.dart';
import '../../core/i18n.dart';

/// "Forecast updated at 06:10. Works offline." for the forecast in use.
String forecastLine(ForecastSnapshot? s) {
  if (s == null) return t('Works offline with saved forecasts.');
  if (s.bundled) return t("Bundled copy of the organisers' forecast. Works offline.");
  if (s.fromCache) return t('Offline copy, saved {time}. Works offline.', {'time': formatDayTime(s.fetchedAt)});
  return t('Forecast updated at {time}. Works offline.', {'time': formatClock(s.fetchedAt)});
}

/// "Needs 3 h of suitable weather".
String needsText(TaskRule task) => task.window == null
    ? t('Needs the whole working period')
    : t('Needs {time} of suitable weather', {'time': formatDuration(task.window!)});

/// The Plan tab for both roles.
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key});

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  bool _busy = false;

  Future<void> _check(AppState app) async {
    setState(() => _busy = true);
    try {
      if (app.role == Role.technician) {
        final result = await app.checkTechnicianForm();
        if (!mounted) return;
        Navigator.of(context, rootNavigator: true)
            .push(MaterialPageRoute(builder: (_) => ResultScreen(result: result)));
      } else {
        final week = await app.findBestDays();
        if (!mounted) return;
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => WeekScreen(week: week)));
      }
    } catch (e) {
      if (mounted) showMessage(context, 'Could not check', describeCheckError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Picks one of the organisers' scenarios, fills the form and checks it.
  Future<void> _openScenarios(AppState app) async {
    final s = await showScenarioSheet(context, app.scenarios);
    if (s == null || !mounted) return;
    await app.applyScenario(s);
    if (mounted) await _check(app);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final manager = app.role == Role.manager;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 16),
                children: [
                  _TopBar(),
                  LargeTitle('WeDriGo', onLongPress: () => showDemoPanel(context)),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Text(t('You are…'), style: AppText.footnote),
                  ),
                  SegmentedControl<Role>(
                    values: Role.values,
                    label: (r) => r == Role.technician ? 'Technician' : 'Manager',
                    selected: app.role,
                    onChanged: app.setRole,
                  ),
                  if (app.scenarios.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    InsetCard(children: [
                      ListRow(
                        title: 'Organiser scenarios',
                        detail: t('{n} test cases from the challenge', {'n': app.scenarios.length}),
                        chevron: true,
                        onTap: () => _openScenarios(app),
                      ),
                    ]),
                  ],
                  SectionHeader(
                    'Plan your task…',
                    trailing: TextLink('…or describe it', onTap: () => showDescribeSheet(context)),
                  ),
                  if (manager) const _ManagerForm() else const _TechnicianForm(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
              child: Column(
                children: [
                  if (manager)
                    Row(children: [
                      Expanded(child: PillButton('Find best days', busy: _busy, onPressed: () => _check(app))),
                      const SizedBox(width: 8),
                      Expanded(
                        child: PillButton('Plan the week', style: PillStyle.tinted, onPressed: () {
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeekJobsScreen()));
                        }),
                      ),
                    ])
                  else
                    PillButton('Check', busy: _busy, onPressed: () => _check(app)),
                  const SizedBox(height: 8),
                  Text(forecastLine(app.lastSnapshot), style: AppText.footnote),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Settings gear on the left, language menu on the right.
class _TopBar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Row(
        children: [
          IconButton(
            tooltip: 'Settings',
            padding: EdgeInsets.zero,
            alignment: Alignment.centerLeft,
            icon: const Icon(Icons.settings_outlined, color: AppColors.accent, size: 26),
            onPressed: () => Navigator.of(context, rootNavigator: true)
                .push(MaterialPageRoute(builder: (_) => const ProfileScreen(firstLaunch: false))),
          ),
          const Spacer(),
          // Language: the phone's by default, or one the user picks.
          PopupMenuButton<String>(
            color: AppColors.card,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            onSelected: app.setLanguage,
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'phone',
                child: _LanguageItem(
                  '${t('Phone language')} (${appLanguages[AppState.phoneLanguage]})',
                  selected: app.languageChoice == 'phone',
                ),
              ),
              for (final e in appLanguages.entries)
                PopupMenuItem(value: e.key, child: _LanguageItem(e.value, selected: app.languageChoice == e.key)),
            ],
            child: Row(
              children: [
                const Icon(Icons.language, color: AppColors.accent, size: 22),
                const SizedBox(width: 6),
                Text(appLanguages[appLanguage]!, style: AppText.body.copyWith(color: AppColors.accent)),
              ],
            ),
          ),
        ],
      );
  }
}

class _LanguageItem extends StatelessWidget {
  final String name;
  final bool selected;

  const _LanguageItem(this.name, {this.selected = false});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text(name, style: AppText.body)),
          if (selected) const Icon(Icons.check, color: AppColors.accent, size: 20),
        ],
      );
}

/// Site menu: shows the site name with up/down arrows.
class SiteMenu extends StatelessWidget {
  final String siteId;
  final ValueChanged<String> onChanged;

  const SiteMenu({super.key, required this.siteId, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return PopupMenuButton<String>(
      color: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final s in app.rules.sites.values)
          PopupMenuItem(value: s.id, child: Text(s.label, style: AppText.body)),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(app.siteById(siteId).label, style: AppText.body.copyWith(color: AppColors.secondary)),
          const Icon(Icons.unfold_more, color: AppColors.secondary, size: 20),
        ],
      ),
    );
  }
}

/// A row with a title on the left and controls on the right.
class FormRow extends StatelessWidget {
  final String title;
  final Widget trailing;
  final String? detail;

  const FormRow(this.title, {super.key, required this.trailing, this.detail});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSizes.rowHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t(title), style: AppText.body),
                    if (detail != null) Text(t(detail!), style: AppText.caption),
                  ],
                ),
              ),
              trailing,
            ],
          ),
        ),
      );
}

class _TechnicianForm extends StatelessWidget {
  const _TechnicianForm();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final f = app.tech;
    final site = app.siteById(f.siteId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InsetCard(children: [
          FormRow('Site',
              trailing: SiteMenu(
                siteId: f.siteId,
                onChanged: app.changeSite,
              )),
          FormRow(
            'Start',
            detail: 'UTC · ${formatLocal(siteTimeToUtc(f.day, f.startMinutes))}',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              PickerPill(formatRelativeDay(f.day, app.clock.today), onTap: () async {
                final d = await pickDay(context, days: app.pickerDays(site), selected: f.day, today: app.clock.today);
                if (d != null) app.update(() => f.day = d);
              }),
              const SizedBox(width: 8),
              PickerPill(formatMinutes(f.startMinutes), onTap: () async {
                final m = await pickTime(context,
                    selected: f.startMinutes, title: 'Start', from: workStartMinutes, to: workEndMinutes);
                if (m != null) app.update(() => f.startMinutes = m);
              }),
            ]),
          ),
        ]),
        const SectionHeader('Task'),
        InsetCard(children: [
          for (final t in app.technicianTasks)
            ListRow(
              title: t.label,
              detail: needsText(t),
              checked: t.id == f.taskId,
              onTap: () => app.update(() => f.taskId = t.id),
            ),
        ]),
        const SectionFooter('The check covers your working day, 08:00–17:00 UTC.'),
      ],
    );
  }
}

class _ManagerForm extends StatelessWidget {
  const _ManagerForm();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final f = app.manager;
    final site = app.siteById(f.siteId);

    Widget taskCard(List<TaskRule> tasks) => InsetCard(children: [
          for (final t in tasks)
            ListRow(
              title: t.label,
              detail: needsText(t),
              checked: t.id == f.taskId,
              onTap: () => app.update(() => f.taskId = t.id),
            ),
        ]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InsetCard(children: [
          FormRow('Site',
              trailing: SiteMenu(
                siteId: f.siteId,
                onChanged: app.changeSite,
              )),
          FormRow(
            'From',
            trailing: PickerPill(formatRelativeDay(f.fromDay, app.clock.today), onTap: () async {
              final d = await pickDay(context, days: app.pickerDays(site), selected: f.fromDay, today: app.clock.today);
              if (d != null) app.update(() => f.fromDay = d);
            }),
          ),
          FormRow(
            'Look ahead',
            trailing: SegmentedControl<int>(
              compact: true,
              values: lookAheadOptions,
              label: (d) => d == 1 ? '1 day' : t('{n} days', {'n': d}),
              selected: f.lookAheadDays,
              onChanged: (d) => app.update(() => f.lookAheadDays = d),
            ),
          ),
        ]),
        if (app.siteTasks.isNotEmpty) ...[
          const SectionHeader('Site tasks'),
          taskCard(app.siteTasks),
        ],
        const SectionHeader('Technician tasks'),
        taskCard(app.technicianTasks),
        const SectionFooter('Working hours $workingHoursText'),
      ],
    );
  }
}
