import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/weather.dart' show phoneDataOff;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/sheets.dart';
import '../../l10n/tr.dart';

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
        Text(tr('Demo controls'), style: AppText.title3, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text(trf('Demo clock: {0} {1}', [formatDay(now), formatClock(now)]),
            style: AppText.subhead, textAlign: TextAlign.center),
        SectionHeader(tr('Demo clock')),
        InsetCard(children: [
          for (final minutes in [10, 30, 60])
            ListRow(
              title: trf('+{0} minutes', [minutes]),
              onTap: () => run(() => app.advanceClock(Duration(minutes: minutes)), trf('Clock moved +{0} min', [minutes])),
            ),
          ListRow(title: tr('Reset clock'), onTap: () => run(app.resetClock, tr('Clock reset'))),
        ]),
        SectionHeader(tr('Connection')),
        InsetCard(children: [
          ListRow(
            title: tr('Phone data'),
            detail: phoneDataOff ? tr('Off: no forecast downloads, alerts go by SMS') : tr('On'),
            trailing: Switch.adaptive(
              value: !phoneDataOff,
              activeTrackColor: AppColors.go,
              onChanged: (on) => app.setPhoneData(on),
            ),
          ),
        ]),
        SectionHeader(tr('Forecast')),
        InsetCard(children: [
          ListRow(
            title: tr('Simulate forecast run'),
            detail: tr('Synthetic storm 40 min from now (simulated)'),
            onTap: () async {
              final message = await app.simulateForecastRun();
              if (context.mounted) showToast(context, message);
            },
          ),
        ]),
        SectionHeader(tr('Demo data')),
        InsetCard(children: [
          ListRow(title: tr('Seed demo jobs'), onTap: () => run(app.seedDemoJobs, tr('Demo jobs added'))),
          ListRow(
            title: tr('Reset demo data'),
            titleStyle: AppText.body.copyWith(color: AppColors.noGo),
            onTap: () => run(app.resetDemoData, tr('Demo data cleared')),
          ),
        ]),
        SectionFooter(tr('Only for the demo. Push, SMS and the storm are simulated.')),
      ],
    );
  }
}
