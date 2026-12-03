// Settings → App date & time: sets the app's "now" for testing, for example
// to an organiser scenario day, so the Plan, the alarms and the assistant all
// work as if it were that day.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/rules.dart' show Role;
import '../../state/app_state.dart';
import '../widgets/basics.dart';
import '../widgets/sheets.dart';

String _dateWithYear(DateTime d) => '${formatDate(siteDay(d))} ${d.toUtc().year}';

class AppTimeSection extends StatelessWidget {
  const AppTimeSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final now = app.clock.now;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('App date & time (testing)'),
        InsetCard(children: [
          ListRow(title: 'Date', value: _dateWithYear(now), chevron: true, onTap: () => _pickDate(context, app)),
          ListRow(title: 'Time (UTC)', value: formatClockShort(now), chevron: true, onTap: () => _pickTime(context, app)),
          ListRow(title: 'Jump to a scenario day', chevron: true, onTap: () => _pickScenario(context, app)),
          ListRow(
            title: 'Reset clock',
            detail: 'Demo day of ${app.siteById(app.tech.siteId).label}',
            onTap: () async {
              await app.resetClock();
              if (context.mounted) showToast(context, 'App time: ${_dateWithYear(app.clock.now)} ${formatClock(app.clock.now)}');
            },
          ),
        ]),
        SectionFooter(
          'The app\'s "now". The clock keeps running from the time you set. '
          'Forecasts exist only for the organisers\' dates of each site. '
          'The assistant chat starts again after a change.'
          '${app.myActive == null ? '' : ' A task is running: moving the time also moves its alarm.'}',
        ),
      ],
    );
  }

  Future<void> _set(BuildContext context, AppState app, DateTime utc, {String? siteId, Role? role}) async {
    await app.setClock(utc, siteId: siteId);
    if (role != null) await app.setRole(role);
    if (!context.mounted) return;
    final site = siteId == null ? '' : ' at ${app.siteById(siteId).label}';
    showToast(context, 'App time: ${_dateWithYear(app.clock.now)} ${formatClock(app.clock.now)}$site');
  }

  Future<void> _pickDate(BuildContext context, AppState app) async {
    final now = app.clock.now.toUtc();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year, now.month, now.day),
      firstDate: DateTime(2024),
      lastDate: DateTime(2027, 12, 31),
      helpText: 'App date (UTC)',
    );
    if (picked == null || !context.mounted) return;
    await _set(context, app, siteTimeToUtc(DateTime.utc(picked.year, picked.month, picked.day), siteMinutes(now)));
  }

  Future<void> _pickTime(BuildContext context, AppState app) async {
    final now = app.clock.now.toUtc();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: now.hour, minute: now.minute),
      helpText: 'App time (UTC)',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !context.mounted) return;
    await _set(context, app, siteTimeToUtc(app.clock.today, picked.hour * 60 + picked.minute));
  }

  /// The organisers' 12 scenarios: 06:00 UTC on the first day, at its site, in its role.
  Future<void> _pickScenario(BuildContext context, AppState app) => showAppSheet<void>(
        context,
        (sheet) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            const SectionHeader('Organiser scenarios'),
            InsetCard(children: [
              for (final s in app.scenarios)
                ListRow(
                  title: '${s.number} · ${app.rules.tasks[s.taskId]?.name ?? s.taskId} · ${app.siteById(s.siteId).label}',
                  detail: 'Attempt ${s.attempt} · ${_dateWithYear(s.dateIni)} · ${s.role == Role.manager ? 'site manager' : 'technician'}',
                  onTap: () async {
                    Navigator.of(sheet).pop();
                    await _set(context, app, siteTimeToUtc(s.dateIni, 6 * 60), siteId: s.siteId, role: s.role);
                  },
                ),
            ]),
            const SectionFooter('Sets the app to 06:00 UTC on the scenario\'s first day, at its site, in its role.'),
          ],
        ),
        tall: true,
      );
}
