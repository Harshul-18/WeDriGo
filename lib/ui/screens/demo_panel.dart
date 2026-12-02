import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/rules.dart' show Role;
import '../../core/weather.dart' show phoneDataOff;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/sheets.dart';

/// Hidden panel for the live demo. Open it by long-pressing the WeDriGo title.
/// Everything here is simulated.
Future<void> showDemoPanel(BuildContext context) => showAppSheet<void>(context, (_) => const _DemoPanel());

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
        const SectionHeader('Demo account'),
        InsetCard(children: [
          for (final r in Role.values)
            ListRow(
              title: r.label,
              checked: app.role == r,
              onTap: () => run(() => app.switchDemoAccount(r), 'Signed in as ${r.label.toLowerCase()}'),
            ),
        ]),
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
        const SectionHeader('Demo data'),
        InsetCard(children: [
          ListRow(title: 'Seed demo jobs', onTap: () => run(app.seedDemoJobs, 'Demo jobs added')),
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
