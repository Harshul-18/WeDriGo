import 'package:flutter/material.dart';

import '../../core/engine.dart';
import '../../core/explain.dart';
import '../../core/format.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/verdict.dart';
import 'result_screen.dart';
import '../../core/i18n.dart';

/// "This week": Go, Delay or No-Go for each day within working hours.
class WeekScreen extends StatelessWidget {
  final WeekResult week;

  const WeekScreen({super.key, required this.week});

  String _window(Assessment? a) {
    if (a == null) return t('No forecast data');
    final slot = a.workSlot;
    if (slot == null) return t('No safe window');
    return a.decision == Decision.delay ? t('From {time}', {'time': formatClock(slot.start)}) : formatSlot(slot.start, slot.end);
  }

  @override
  Widget build(BuildContext context) {
    final best = week.bestDay;
    final need = week.task.window == null ? t('whole working period') : formatDuration(week.task.window!);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 24),
          children: [
            const Align(alignment: Alignment.centerLeft, child: BackLink('Plan')),
            LargeTitle('This week', subtitle: '${week.task.label} · ${week.site.label} · ${t('needs {need}', {'need': need})}'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
              child: best == null
                  ? Text(t('No safe day in this period.'), style: AppText.headline)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t('Best day'),
                            style: AppText.footnote.copyWith(
                                color: verdictColor(best.assessment!.decision), fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(formatDateLong(best.day), style: AppText.title2),
                        const SizedBox(height: 2),
                        Text(
                          '${formatSlot(best.assessment!.workSlot!.start, best.assessment!.workSlot!.end)} · '
                          '${t('{need} of safe weather', {'need': formatDuration(best.assessment!.required)})}',
                          style: AppText.subhead,
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 16),
            InsetCard(children: [
              for (final d in week.days)
                _DayRow(
                  day: d,
                  window: _window(d.assessment),
                  highlighted: identical(d, best),
                  onTap: d.assessment == null
                      ? null
                      : () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => ResultScreen(
                              result: CheckResult(d.assessment!, week.snapshot),
                              forManager: true,
                              backLabel: 'This week',
                            ),
                          )),
                ),
            ]),
            const SectionFooter(
              'Working hours 08:00–17:00 UTC. Forecasts further ahead are less certain, so re-check the day before.',
            ),
          ],
        ),
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  final DayResult day;
  final String window;
  final bool highlighted;
  final VoidCallback? onTap;

  const _DayRow({required this.day, required this.window, required this.highlighted, this.onTap});

  @override
  Widget build(BuildContext context) {
    final a = day.assessment;
    return Material(
      color: highlighted ? AppColors.go.withValues(alpha: 0.1) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              SizedBox(
                width: 56,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(formatWeekdayShort(day.day), style: AppText.headline),
                    Text('${day.day.day} ${formatDate(day.day).split(' ').last}', style: AppText.caption),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(window, style: AppText.headline),
                    if (a != null) Text(dayReason(a), style: AppText.subhead),
                  ],
                ),
              ),
              VerdictBadge(a?.decision),
            ],
          ),
        ),
      ),
    );
  }
}
