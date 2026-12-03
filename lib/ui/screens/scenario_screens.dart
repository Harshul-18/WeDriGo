import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/i18n.dart';
import '../../core/scenarios.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';
import '../widgets/verdict.dart';

/// "4 · Blade delamination repair · Schonwohld · Attempt 1 · 16 Mar 2025".
String scenarioTitle(AppState app, Scenario s) {
  final task = app.rules.tasks[s.taskId]?.label ?? s.taskId;
  final site = app.rules.sites[s.siteId]?.label ?? s.siteId;
  return '${s.number} · $task · $site · ${t('Attempt {n}', {'n': s.attempt})} · '
      '${formatDate(s.dateIni)} ${s.dateIni.year}';
}

/// The organisers' 12 scenarios. Returns the one the user taps.
Future<Scenario?> showScenarioSheet(BuildContext context, List<Scenario> scenarios) =>
    showAppSheet<Scenario>(
      context,
      tall: true,
      (context) {
        final app = context.read<AppState>();
        return Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 16),
            children: [
              const SheetHeader('Organiser scenarios'),
              Text(t('Tasks 1–3 open as manager, 4–6 as technician.'), style: AppText.subhead),
              const SizedBox(height: 12),
              InsetCard(children: [
                for (final s in scenarios)
                  ListRow(
                    title: scenarioTitle(app, s),
                    chevron: true,
                    onTap: () => Navigator.of(context).pop(s),
                  ),
              ]),
            ],
          ),
        );
      },
    );

/// "Run all 12 scenarios": one row per assessed day, copyable as CSV.
class ScenarioSummaryScreen extends StatefulWidget {
  const ScenarioSummaryScreen({super.key});

  @override
  State<ScenarioSummaryScreen> createState() => _ScenarioSummaryScreenState();
}

class _ScenarioSummaryScreenState extends State<ScenarioSummaryScreen> {
  late final Future<List<ScenarioRow>> _rows = context.read<AppState>().runAllScenarios();

  /// The table as CSV, in English, for comparing with the organisers.
  String _csv(List<ScenarioRow> rows) {
    final lines = ['scenario,number,task_id,site_id,attempt,day_utc,verdict,window_utc,first_limit_broken'];
    for (final r in rows) {
      final s = r.scenario;
      final day = '${r.day.year}-${r.day.month.toString().padLeft(2, '0')}-${r.day.day.toString().padLeft(2, '0')}';
      lines.add([s.id, s.number, s.taskId, s.siteId, s.attempt, day, r.verdict, r.window, '"${r.firstBroken}"'].join(','));
    }
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return Scaffold(
      body: SafeArea(
        child: FutureBuilder<List<ScenarioRow>>(
          future: _rows,
          builder: (context, snap) {
            final rows = snap.data;
            return ListView(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 24),
              children: [
                const BackLink('Plan'),
                const LargeTitle('All scenarios', subtitle: 'Times in UTC'),
                if (rows == null)
                  const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
                else ...[
                  PillButton(
                    'Copy as CSV',
                    style: PillStyle.tinted,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _csv(rows)));
                      if (context.mounted) showToast(context, t('Copied {n} rows', {'n': rows.length}));
                    },
                  ),
                  const SizedBox(height: 8),
                  InsetCard(children: [
                    for (final r in rows)
                      ListRow(
                        leading: StatusDot(r.assessment == null ? AppColors.grey : verdictColor(r.assessment!.decision)),
                        title: '${r.scenario.id} · ${r.verdict} · ${formatDate(r.day)}',
                        titleStyle: AppText.headline,
                        detail: [
                          scenarioTitle(app, r.scenario),
                          if (r.window.isNotEmpty) '${t('Window')} ${r.window} UTC',
                          if (r.firstBroken.isNotEmpty) r.firstBroken,
                        ].where((l) => l.isNotEmpty).join('\n'),
                      ),
                  ]),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
