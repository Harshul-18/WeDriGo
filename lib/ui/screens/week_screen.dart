import 'package:flutter/material.dart';

import '../../core/engine.dart';
import '../../core/explain.dart';
import '../../core/format.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/verdict.dart';
import 'result_screen.dart';

/// "This week": Go, Delay or No-Go for each day within working hours.
class WeekScreen extends StatelessWidget {
  final WeekResult week;

  const WeekScreen({super.key, required this.week});

  String _window(DayResult day) {
    final a = day.assessment;
    if (a == null) return 'No forecast data';
    final slot = a.workSlot;
    if (slot == null) return 'No safe window';
    return a.decision == Decision.delay ? 'From ${formatClock(slot.start)}' : formatSlot(slot.start, slot.end);
  }

  @override
  Widget build(BuildContext context) {
    final best = week.bestDay;
    final need = week.task.window == null ? 'whole working period' : formatDuration(week.task.window!);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 24),
          children: [
            const Align(alignment: Alignment.centerLeft, child: BackLink('Plan')),
            LargeTitle('This week', subtitle: '${week.task.label} · ${week.site.label} · needs $need'),
            const SizedBox(height: 12),
            if (week.notice != null) ...[
              Container(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                decoration: BoxDecoration(
                  color: AppColors.delay.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppSizes.cardRadius),
                ),
                child: Text(week.notice!, style: AppText.footnote),
              ),
              const SizedBox(height: 12),
            ],
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
              child: best == null
                  ? const Text('No safe day in this period.', style: AppText.headline)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Best day',
                            style: AppText.footnote.copyWith(
                                color: verdictColor(best.assessment!.decision), fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(formatDateLong(best.day), style: AppText.title2),
                        const SizedBox(height: 2),
                        Text(
                          '${formatSlot(best.assessment!.workSlot!.start, best.assessment!.workSlot!.end)}'
                          ' · ${formatDuration(best.assessment!.required)} of safe weather'
                          '${week.nearbyCheck ? ', clear ${managerWeatherBuffer.inHours} h either side' : ''}',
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
                  window: _window(d),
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
            SectionFooter(
              week.nearbyCheck
                  ? 'Tap a day for details. From ${managerForecastLeadTime.inHours} h after the forecast download, '
                      'a time is No-Go when a limit breaks within ${managerWeatherBuffer.inHours} h before or after it. '
                      'Forecasts further ahead are less certain, so re-check the day before.'
                  : 'Tap a day for details. Forecasts further ahead are less certain, so re-check the day before.',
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
