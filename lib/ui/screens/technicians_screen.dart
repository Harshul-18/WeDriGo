import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../data/control_room.dart';
import '../../data/people.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import 'demo_panel.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import 'active_task_screen.dart' show callNumber;
import '../../core/i18n.dart';

/// The manager's view of their technicians: who is on site, planned work,
/// and escalations when a technician does not confirm an alert.
class TechniciansScreen extends StatelessWidget {
  const TechniciansScreen({super.key});

  static (Color, String) _status(TechnicianStatus s) => switch (s) {
        TechnicianStatus.ok => (AppColors.go, 'OK'),
        TechnicianStatus.climbingDown => (AppColors.delay, 'Climbing down'),
        TechnicianStatus.noReply => (AppColors.noGo, 'No reply'),
        TechnicianStatus.overdue => (AppColors.noGo, 'Overdue'),
        TechnicianStatus.done => (AppColors.grey, 'Done'),
      };

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final now = app.clock.now;
    final room = app.room;
    final onSite = room.active;
    final attention = room.needAttention;
    final planned = [
      for (final j in app.assigned)
        if (j.status != AssignedStatus.done && j.end.isAfter(now) && !onSite.any((c) => c.assignedJobId == j.id)) j,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final today = app.clock.today;
    final checkedOut = [for (final c in room.checkIns) if (!c.active && siteDay(c.checkedOutAt!) == today) c];
    final lastCheck = onSite.isEmpty
        ? null
        : onSite.map((c) => c.forecastCheckedAt).reduce((a, b) => a.isAfter(b) ? a : b);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 16, AppSizes.page, 24),
          children: [
            LargeTitle('Technicians', subtitle: '${app.siteById(app.form.siteId).label} · Today', onLongPress: () => showDemoPanel(context)),
            const SizedBox(height: 12),
            if (attention.isNotEmpty)
              _EscalationCard(checkIn: attention.first, now: now)
            else
              StatusCard(
                dot: AppColors.go,
                title: 'All technicians OK',
                detail: lastCheck == null
                    ? 'Nobody is on site.'
                    : t('Forecast checked at {time}. Nothing affects anyone on site.', {'time': formatClock(lastCheck)}),
              ),
            if (onSite.isNotEmpty) ...[
              const SectionHeader('On site now'),
              InsetCard(children: [
                for (final c in onSite)
                  () {
                    final (color, label) = _status(c.statusAt(now));
                    return ListRow(
                      leading: StatusDot(color),
                      title: c.technician,
                      titleStyle: AppText.headline,
                      detail: t('{task} · down by {time}', {'task': t(c.taskLabel), 'time': formatClock(c.mustBeDownBy)}) +
                          (c.simulated ? t(' · simulated') : ''),
                      trailing: Text(label, style: AppText.headline.copyWith(color: color)),
                    );
                  }(),
              ]),
            ],
            if (planned.isNotEmpty) ...[
              const SectionHeader('Planned'),
              InsetCard(children: [
                for (final j in planned)
                  ListRow(
                    leading: const StatusDot(AppColors.accent),
                    title: j.assignee,
                    titleStyle: AppText.headline,
                    detail: '${t(j.taskLabel)} · ${formatDay(j.start)} ${formatSlot(j.start, j.end)}'
                        '${j.simulated ? t(' · simulated') : ''}',
                    trailing: Text(t('Planned'), style: AppText.headline.copyWith(color: AppColors.accent)),
                  ),
              ]),
            ],
            if (checkedOut.isNotEmpty) ...[
              const SectionHeader('Checked out'),
              InsetCard(children: [
                for (final c in checkedOut)
                  ListRow(
                    leading: const StatusDot(AppColors.grey),
                    title: c.technician,
                    titleStyle: AppText.headline,
                    detail: t('{task} · out at {time}', {'task': t(c.taskLabel), 'time': formatClock(c.checkedOutAt!)}) +
                        (c.simulated ? t(' · simulated') : ''),
                    trailing: Text(t('Done'), style: AppText.headline.copyWith(color: AppColors.grey)),
                  ),
              ]),
            ],
            const SectionFooter(
              'Push and SMS are simulated in this demo. '
              'SMS goes out only when a phone has had no data for 30 minutes or the climb-down is close.',
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                '${room.pushCount} push · ${room.smsCount} SMS · SMS cost \$${room.smsCostUsd.toStringAsFixed(2)} (simulated)',
                style: AppText.footnote,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EscalationCard extends StatelessWidget {
  final CheckIn checkIn;
  final DateTime now;

  const _EscalationCard({required this.checkIn, required this.now});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final c = checkIn;
    final overdue = c.statusAt(now) == TechnicianStatus.overdue;
    final sentBy = c.smsSentAt != null ? 'sent by SMS at ${formatClock(c.smsSentAt!)}' : 'sent at ${formatClock(c.alertSince!)}';
    final detail = overdue
        ? 'Not checked out ${overdueGrace.inMinutes} min after "be down by" ${formatClock(c.mustBeDownBy)}.'
        : 'Alert $sentBy. No OK after ${replyTimeout.inMinutes} minutes.'
            '${c.offlineSince != null ? ' Their phone has had no data since ${formatClock(c.offlineSince!)}.' : ''}';
    final phone = demoPhoneOf(c.technician) ?? (c.technician == app.phoneTechnician ? app.technicianProfile.phone : '');
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
      decoration: BoxDecoration(color: AppColors.noGo, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(overdue ? '${c.technician} is overdue' : 'No reply from ${c.technician}',
              style: AppText.title3.copyWith(color: Colors.white)),
          const SizedBox(height: 6),
          Text(detail, style: AppText.callout.copyWith(color: Colors.white)),
          const SizedBox(height: 14),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppSizes.buttonRadius),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppSizes.buttonRadius),
              onTap: () => showMessage(
                context,
                'Site radio',
                'Use your site radio, channel 3. An app can\'t operate the radio.',
              ),
              child: SizedBox(
                height: AppSizes.buttonHeight,
                child: Center(
                  child: Text(t('Call on site radio, channel 3'), style: AppText.headline.copyWith(color: AppColors.noGo)),
                ),
              ),
            ),
          ),
          PillButton(
            'Call ${c.technician}',
            style: PillStyle.plain,
            color: Colors.white,
            onPressed: phone.isEmpty ? null : () => callNumber(context, phone),
          ),
        ],
      ),
    );
  }
}
