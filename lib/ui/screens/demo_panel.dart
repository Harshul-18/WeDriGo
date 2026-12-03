import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/weather.dart' show phoneDataOff;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/sheets.dart';
import 'assistant_screen.dart';
import 'scenario_screens.dart';
import 'week_planner_screens.dart';

/// Hidden panel for the live demo. Open it by long-pressing the WeDriGo title.
/// Everything here is simulated.
Future<void> showDemoPanel(BuildContext context) => showAppSheet<void>(context, (_) => const _DemoPanel(), tall: true);

class _DemoPanel extends StatelessWidget {
  const _DemoPanel();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final now = app.clock.now;

    Future<void> run(Future<void> Function() action, String done) async {
      await action();
      if (context.mounted) showToast(context, done);
    }

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 16),
      children: [
        const Text('Demo controls', style: AppText.title3, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text('Demo clock: ${formatDay(now)} ${formatClock(now)}',
            style: AppText.subhead, textAlign: TextAlign.center),
        const SectionHeader('Demo clock'),
        InsetCard(children: [
          for (final minutes in [10, 30, 60])
            ListRow(
              title: '+$minutes minutes',
              onTap: () => run(() => app.advanceClock(Duration(minutes: minutes)), 'Clock moved +$minutes min'),
            ),
          ListRow(title: 'Reset clock', onTap: () => run(app.resetClock, 'Clock reset')),
        ]),
        const SectionHeader('Connection'),
        InsetCard(children: [
          ListRow(
            title: 'Phone data',
            detail: phoneDataOff ? 'Off: no forecast downloads, alerts go by SMS' : 'On',
            trailing: Switch.adaptive(
              value: !phoneDataOff,
              activeTrackColor: AppColors.go,
              onChanged: (on) => app.setPhoneData(on),
            ),
          ),
        ]),
        const SectionHeader('Offline assistant'),
        InsetCard(children: [
          ListRow(title: 'Status', value: aiStatusText(app.ai)),
          ListRow(title: 'AI outputs: ${app.ai.outputs}, rejected: ${app.ai.rejected}'),
          ListRow(
            title: 'Use the AI',
            detail: app.ai.enabled ? 'On' : 'Off: rules and keywords only',
            trailing: Switch.adaptive(
              value: app.ai.enabled,
              activeTrackColor: AppColors.go,
              onChanged: (on) => app.ai.setEnabled(on),
            ),
          ),
        ]),
        const SectionHeader('Climb-down'),
        InsetCard(children: [
          ListRow(
            title: 'Fire climb-down alarm now',
            detail: app.myActive == null ? 'Start a task first' : 'Moves the demo clock to the alarm',
            enabled: app.myActive != null,
            onTap: () async {
              Navigator.of(context).pop();
              await app.fireClimbDownNow();
            },
          ),
        ]),
        const SectionHeader('Forecast'),
        InsetCard(children: [
          ListRow(
            title: 'Simulate forecast run',
            detail: 'Synthetic storm 40 min from now (simulated)',
            onTap: () async {
              final message = await app.simulateForecastRun();
              if (context.mounted) showToast(context, message);
            },
          ),
        ]),
        const SectionHeader('Organiser scenarios'),
        InsetCard(children: [
          ListRow(
            title: 'Run all 12 scenarios',
            detail: 'Verdict, window and first limit broken. Copy as CSV.',
            chevron: true,
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context, rootNavigator: true)
                  .push(MaterialPageRoute(builder: (_) => const ScenarioSummaryScreen()));
            },
          ),
        ]),
        const SectionHeader('Demo data'),
        InsetCard(children: [
          ListRow(title: 'Seed demo jobs', onTap: () => run(app.seedDemoJobs, 'Demo jobs added')),
          ListRow(
            title: 'Seed week jobs',
            detail: '6 jobs for the week of 24 March 2025',
            chevron: true,
            onTap: () {
              app.seedWeekJobs();
              Navigator.of(context).pop();
              Navigator.of(context, rootNavigator: true)
                  .push(MaterialPageRoute(builder: (_) => const WeekJobsScreen()));
            },
          ),
          ListRow(
            title: 'Reset demo data',
            titleStyle: AppText.body.copyWith(color: AppColors.noGo),
            onTap: () => run(app.resetDemoData, 'Demo data cleared'),
          ),
        ]),
        const SectionFooter('Only for the demo. Push, SMS and the storm are simulated.'),
      ],
    );
  }
}
