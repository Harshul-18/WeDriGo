import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/engine.dart' show managerForecastLeadTime, managerWeatherBuffer;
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
import 'week_screen.dart';

/// "Forecast updated at 06:10. Works offline." for the forecast in use.
String forecastLine(ForecastSnapshot? s) {
  if (s == null) return 'Works offline with saved forecasts.';
  if (s.bundled) return 'Bundled demo forecast. Works offline.';
  if (s.fromCache) return 'Offline copy, saved ${formatDayTime(s.fetchedAt)}. Works offline.';
  return 'Forecast updated at ${formatClock(s.fetchedAt)}. Works offline.';
}

/// "Needs 3 h of suitable weather".
String needsText(TaskRule t) =>
    t.window == null ? 'Needs the whole working period' : 'Needs ${formatDuration(t.window!)} of suitable weather';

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
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Text('You are…', style: AppText.footnote),
                  ),
                  SegmentedControl<Role>(
                    values: Role.values,
                    label: (r) => r == Role.technician ? 'Technician' : 'Manager',
                    selected: app.role,
                    onChanged: app.setRole,
                  ),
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
                  PillButton(manager ? 'Find best days' : 'Check', busy: _busy, onPressed: () => _check(app)),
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
  Widget build(BuildContext context) => Row(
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
          PopupMenuButton<String>(
            color: AppColors.card,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'en', child: _LanguageItem('English', selected: true)),
              for (final l in ['Deutsch', 'Español', 'Dansk'])
                PopupMenuItem(enabled: false, child: _LanguageItem(l, note: 'Coming soon')),
            ],
            child: Row(
              children: [
                const Icon(Icons.language, color: AppColors.accent, size: 22),
                const SizedBox(width: 6),
                Text('English', style: AppText.body.copyWith(color: AppColors.accent)),
              ],
            ),
          ),
        ],
      );
}

class _LanguageItem extends StatelessWidget {
  final String name;
  final bool selected;
  final String? note;

  const _LanguageItem(this.name, {this.selected = false, this.note});

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text(name, style: AppText.body.copyWith(color: note == null ? AppColors.text : AppColors.secondary))),
          if (note != null) Text(note!, style: AppText.footnote),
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
                    Text(title, style: AppText.body),
                    if (detail != null) Text(detail!, style: AppText.caption),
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
            detail: 'Local time',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              PickerPill(formatRelativeDay(f.day, app.clock.today), onTap: () async {
                final d = await pickDay(context, days: app.pickerDays(site), selected: f.day, today: app.clock.today);
                if (d != null) app.update(() => f.day = d);
              }),
              const SizedBox(width: 8),
              PickerPill(formatMinutes(f.startMinutes), onTap: () async {
                final m = await pickTime(context, selected: f.startMinutes, title: 'Start');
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
        const SectionFooter('The check covers the next 24 hours from your start time.'),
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
          FormRow(
            'Nearby weather check',
            detail: 'From ${managerForecastLeadTime.inHours} h after the forecast download, a time is No-Go '
                'when a limit breaks within ${managerWeatherBuffer.inHours} h before or after it.',
            trailing: Switch.adaptive(
              value: app.managerTimingCheckEnabled,
              onChanged: app.setManagerTimingCheckEnabled,
            ),
          ),
        ]),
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
              values: const [1, 3, 7],
              label: (d) => d == 1 ? '1 day' : '$d days',
              selected: f.lookAheadDays,
              onChanged: (d) => app.update(() => f.lookAheadDays = d),
            ),
          ),
          FormRow(
            'Working hours',
            detail: 'Local time',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              PickerPill(formatMinutes(f.workStartMinutes), onTap: () async {
                final m = await pickTime(context, selected: f.workStartMinutes, title: 'Work starts');
                if (m != null) app.update(() => f.workStartMinutes = m);
              }),
              const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('–', style: AppText.body)),
              PickerPill(formatMinutes(f.workEndMinutes), onTap: () async {
                final m = await pickTime(context, selected: f.workEndMinutes, title: 'Work ends');
                if (m != null) app.update(() => f.workEndMinutes = m);
              }),
            ]),
          ),
        ]),
        if (app.siteTasks.isNotEmpty) ...[
          const SectionHeader('Site tasks'),
          taskCard(app.siteTasks),
        ],
        const SectionHeader('Technician tasks'),
        taskCard(app.technicianTasks),
      ],
    );
  }
}
