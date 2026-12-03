import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../../l10n/tr.dart';

/// The dot colour for a logged decision ("Go", "Delay" or "No-Go").
Color _colorFor(String decision) => switch (decision) {
      'Go' => AppColors.go,
      'Delay' => AppColors.delay,
      _ => AppColors.noGo,
    };

/// Every check the app made on this phone, newest first.
class DecisionLogScreen extends StatelessWidget {
  const DecisionLogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final log = context.watch<AppState>().log;
    final entries = log.entries;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 24),
          children: [
            BackLink(tr('Settings')),
            LargeTitle(tr('Decision log')),
            if (entries.isEmpty)
              Padding(
                padding: EdgeInsets.only(top: 16),
                child: Text(tr('No checks yet.'), style: AppText.subhead),
              )
            else ...[
              PillButton(
                tr('Copy as CSV'),
                style: PillStyle.tinted,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: log.toCsv()));
                  if (context.mounted) showToast(context, trf('Copied {0} entries', [entries.length]));
                },
              ),
              const SizedBox(height: 8),
              InsetCard(children: [
                for (final e in entries)
                  ListRow(
                    leading: StatusDot(_colorFor(e.decision)),
                    title: '${e.decision} · ${e.task}',
                    titleStyle: AppText.headline,
                    detail: trf('{0}, {1}\nChecked {2}{3}\n{4}', [e.site, formatDayTime(e.plannedStart), formatDayTime(e.checkedAt), e.fromCache ? tr(' · saved forecast') : '', e.reason]),
                  ),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}
