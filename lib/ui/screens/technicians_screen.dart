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
import '../../l10n/tr.dart';

/// The manager's view of their technicians: who is on site, planned work,
/// and escalations when a technician does not confirm an alert.
class TechniciansScreen extends StatelessWidget {
  const TechniciansScreen({super.key});

  static (Color, String) _status(TechnicianStatus s) => switch (s) {
        TechnicianStatus.ok => (AppColors.go, 'OK'),
        TechnicianStatus.climbingDown => (AppColors.delay, tr('Climbing down')),
        TechnicianStatus.noReply => (AppColors.noGo, tr('No reply')),
        TechnicianStatus.overdue => (AppColors.noGo, tr('Overdue')),
        TechnicianStatus.done => (AppColors.grey, tr('Done')),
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
            LargeTitle(tr('Technicians'), subtitle: trf('{0} · Today', [app.siteById(app.form.siteId).label]), onLongPress: () => showDemoPanel(context)),
            const SizedBox(height: 12),
            if (attention.isNotEmpty)
              _EscalationCard(checkIn: attention.first, now: now)
            else
              StatusCard(
                dot: AppColors.go,
                title: tr('All technicians OK'),
                detail: lastCheck == null
                    ? tr('Nobody is on site.')
                    : trf('Forecast checked at {0}. Nothing affects anyone on site.', [formatClock(lastCheck)]),
              ),
            if (onSite.isNotEmpty) ...[
              SectionHeader(tr('On site now')),
              InsetCard(children: [
                for (final c in onSite)
                  () {
                    final (color, label) = _status(c.statusAt(now));
                    return ListRow(
                      leading: StatusDot(color),
                      title: c.technician,
                      titleStyle: AppText.headline,
                      detail: trf('{0} · down by {1}{2}', [c.taskLabel, formatClock(c.mustBeDownBy), c.simulated ? tr(' · simulated') : '']),
                      trailing: Text(label, style: AppText.headline.copyWith(color: color)),
                    );
                  }(),
              ]),
            ],
            if (planned.isNotEmpty) ...[
              SectionHeader(tr('Planned')),
              InsetCard(children: [
                for (final j in planned)
                  ListRow(
                    leading: const StatusDot(AppColors.accent),
                    title: j.assignee,
                    titleStyle: AppText.headline,
                    detail: '${j.taskLabel} · ${formatDay(j.start)} ${formatSlot(j.start, j.end)}'
                        '${j.simulated ? ' · simulated' : ''}',
                    trailing: Text(tr('Planned'), style: AppText.headline.copyWith(color: AppColors.accent)),
                  ),
              ]),
            ],
            if (checkedOut.isNotEmpty) ...[
              SectionHeader(tr('Checked out')),
              InsetCard(children: [
                for (final c in checkedOut)
                  ListRow(
                    leading: const StatusDot(AppColors.grey),
                    title: c.technician,
                    titleStyle: AppText.headline,
                    detail: trf('{0} · out at {1}{2}', [c.taskLabel, formatClock(c.checkedOutAt!), c.simulated ? tr(' · simulated') : '']),
                    trailing: Text(tr('Done'), style: AppText.headline.copyWith(color: AppColors.grey)),
                  ),
              ]),
            ],
            SectionFooter(
              tr('Push and SMS are simulated in this demo. SMS goes out only when a phone has had no data for 30 minutes or the climb-down is close.'),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                trf('{0} push · {1} SMS · SMS cost \${2} (simulated)', [room.pushCount, room.smsCount, room.smsCostUsd.toStringAsFixed(2)]),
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
    final sentBy = c.smsSentAt != null ? trf('sent by SMS at {0}', [formatClock(c.smsSentAt!)]) : trf('sent at {0}', [formatClock(c.alertSince!)]);
    final detail = overdue
        ? trf('Not checked out {0} min after "be down by" {1}.', [overdueGrace.inMinutes, formatClock(c.mustBeDownBy)])
        : trf('Alert {0}. No OK after {1} minutes.{2}', [sentBy, replyTimeout.inMinutes, c.offlineSince != null ? trf(' Their phone has had no data since {0}.', [formatClock(c.offlineSince!)]) : '']);
    final phone = demoPhoneOf(c.technician) ?? (c.technician == app.phoneTechnician ? app.technicianProfile.phone : '');
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
      decoration: BoxDecoration(color: AppColors.noGo, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(overdue ? trf('{0} is overdue', [c.technician]) : trf('No reply from {0}', [c.technician]),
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
                tr('Site radio'),
                tr('Use your site radio, channel 3. An app can\'t operate the radio.'),
              ),
              child: SizedBox(
                height: AppSizes.buttonHeight,
                child: Center(
                  child: Text(tr('Call on site radio, channel 3'), style: AppText.headline.copyWith(color: AppColors.noGo)),
                ),
              ),
            ),
          ),
          PillButton(
            trf('Call {0}', [c.technician]),
            style: PillStyle.plain,
            color: Colors.white,
            onPressed: phone.isEmpty ? null : () => callNumber(context, phone),
          ),
        ],
      ),
    );
  }
}
