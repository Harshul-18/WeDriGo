import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/interfaces.dart';
import '../../core/format.dart';
import '../../data/control_room.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import 'assistant_chat_screen.dart';
import 'demo_panel.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import 'sms_screens.dart';

/// Opens the phone's dialer with [number].
Future<void> callNumber(BuildContext context, String number) async {
  final ok = await launchUrl(Uri(scheme: 'tel', path: number.replaceAll(' ', '')));
  if (!ok && context.mounted) showToast(context, 'Call $number');
}

/// The task in progress, full screen, without the tab bar. The app reopens
/// here until the technician checks out.
class ActiveTaskScreen extends StatefulWidget {
  const ActiveTaskScreen({super.key});

  @override
  State<ActiveTaskScreen> createState() => _ActiveTaskScreenState();
}

class _ActiveTaskScreenState extends State<ActiveTaskScreen> {
  final HandsFreeConfirmation _volume = VolumeButtonHold();
  Timer? _timer;
  DateTime? _lastRing;
  bool _listening = false;

  static const _ringEvery = Duration(seconds: 25);

  @override
  void initState() {
    super.initState();
    // Updates the countdown and rings while an alert waits for "OK".
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _everySecond());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _volume.stop();
    super.dispose();
  }

  void _everySecond() {
    if (!mounted) return;
    final app = context.read<AppState>();
    final c = app.myActive;
    final ringing = c != null && c.alertRinging;
    if (ringing) {
      final last = _lastRing;
      if (last == null || DateTime.now().difference(last) >= _ringEvery) {
        _lastRing = DateTime.now();
        HapticFeedback.vibrate();
        SystemSound.play(SystemSoundType.alert);
      }
      if (!_listening) {
        _listening = true;
        _volume.start(app.confirmAlert);
      }
    } else {
      _lastRing = null;
      if (_listening) {
        _listening = false;
        _volume.stop();
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = app.myActive;
    if (c == null) return const Scaffold();
    final now = app.clock.now;
    final ringing = c.alertRinging;
    final confirmed = c.alertConfirmedAt != null;
    final offline = !app.room.phoneOnline;
    final urgent = ringing || confirmed || c.phoneDownBy.difference(now) <= c.descent;
    final showSms = c.smsSentAt != null && c.smsRepliedAt == null && app.smsOpenedFor != c.smsSentAt;

    final cards = <Widget>[
      if (c.backOnlineAt != null && !offline) ...[
        StatusCard(dot: AppColors.go, title: 'Back online', detail: 'Forecast updated at ${formatClock(c.forecastCheckedAt)}.'),
        if (c.smsSentAt != null)
          StatusCard(
            dot: AppColors.delay,
            title: '1 alert came by SMS at ${formatClock(c.smsSentAt!)}',
            detail: '${c.smsText} ${c.smsRepliedAt != null ? 'You replied OK.' : 'Not answered yet.'}',
          ),
      ],
      _Countdown(checkIn: c, now: now, urgent: urgent),
      if (ringing)
        c.alarmRung && c.alertText!.startsWith('Climb-down')
            ? const StatusCard(dot: AppColors.accent, title: 'Climb-down alarm', detail: 'Rings and vibrates until you confirm.')
            : StatusCard(
                dot: AppColors.delay,
                title: offline ? 'Alert came by SMS' : 'Supervisor informed',
                detail: offline ? 'Reply OK to the SMS, or confirm here.' : 'The control room sees the new alert.',
              )
      else if (confirmed)
        StatusCard(
          dot: AppColors.delay,
          title: 'Climbing down',
          detail: 'Supervisor informed (simulated). Reminder at '
              '${formatClock(c.phoneDownBy.subtract(const Duration(minutes: 5)))}.',
        )
      else if (offline) ...[
        StatusCard(
          dot: AppColors.delay,
          title: 'Forecast is ${formatDuration(now.difference(c.forecastCheckedAt))} old',
          detail: 'Saved at ${formatClock(c.forecastCheckedAt)}. The climb-down alarm still works offline.',
        ),
        StatusCard(
          dot: AppColors.accent,
          title: 'Climb-down alarm at ${formatClock(c.climbDownAt)}',
          detail: 'Set on this phone. Works without signal.',
        ),
      ] else ...[
        StatusCard(
          dot: AppColors.go,
          title: 'Conditions still OK',
          detail: 'Forecast checked at ${formatClock(c.forecastCheckedAt)}. You get an alert if it changes.',
        ),
        StatusCard(
          dot: AppColors.accent,
          title: 'Climb-down alarm at ${formatClock(c.climbDownAt)}',
          detail: 'Rings and vibrates until you confirm.',
        ),
      ],
      if (c.escalated && ringing)
        const StatusCard(
          dot: AppColors.noGo,
          title: 'Supervisor alerted',
          detail: 'No confirmation within 5 minutes. Expect a call on the site radio.',
        ),
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) showToast(context, 'Finish the task first: tap "I\'m down safely".');
      },
      child: Stack(
        children: [
          Scaffold(
            body: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 16),
                      children: [
                        LargeTitle('Active task', subtitle: '${c.taskLabel} · ${c.siteLabel}', onLongPress: () => showDemoPanel(context)),
                        const SizedBox(height: 12),
                        if (ringing) ...[_AlertBanner(text: c.alertText ?? ''), const SizedBox(height: 12)],
                        if (offline) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(color: AppColors.fill, borderRadius: BorderRadius.circular(12)),
                            child: Text('No data signal · alerts come by SMS',
                                style: AppText.subhead.copyWith(color: AppColors.text, fontWeight: FontWeight.w600)),
                          ),
                          const SizedBox(height: 12),
                        ],
                        for (final card in cards) ...[card, const SizedBox(height: 12)],
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 8),
                    child: Column(
                      children: [
                        if (ringing) ...[
                          PillButton('OK, climbing down', color: AppColors.noGo, onPressed: app.confirmAlert),
                          const SizedBox(height: 6),
                          const Text('Hands busy? Hold a volume button.', style: AppText.footnote),
                        ] else
                          PillButton("I'm down safely", onPressed: app.finishTask),
                        PillButton(
                          app.profile!.managerName.isEmpty ? 'Call site manager' : 'Call ${app.profile!.managerName}',
                          style: PillStyle.plain,
                          onPressed: app.profile!.managerPhone.isEmpty
                              ? null
                              : () => callNumber(context, app.profile!.managerPhone),
                        ),
                        // The tabs are hidden during a task: the assistant opens from here.
                        TextButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const AssistantChatScreen(pushed: true)),
                          ),
                          child: const Text('Ask the assistant (why, time left, what happens later)'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showSms) Positioned.fill(child: LockScreenSms(checkIn: c)),
        ],
      ),
    );
  }
}

class _AlertBanner extends StatelessWidget {
  final String text;

  const _AlertBanner({required this.text});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
        decoration: BoxDecoration(color: AppColors.noGo, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.warning_rounded, color: Colors.white, size: 28),
              const SizedBox(width: 8),
              Expanded(child: Text('Start climbing down now', style: AppText.title3.copyWith(color: Colors.white))),
            ]),
            const SizedBox(height: 6),
            Text(text, style: AppText.callout.copyWith(color: Colors.white)),
          ],
        ),
      );
}

/// The big countdown to "be down by", with a progress bar.
class _Countdown extends StatelessWidget {
  final CheckIn checkIn;
  final DateTime now;
  final bool urgent;

  const _Countdown({required this.checkIn, required this.now, required this.urgent});

  @override
  Widget build(BuildContext context) {
    final c = checkIn;
    final left = c.phoneDownBy.difference(now);
    final total = c.phoneDownBy.difference(c.workStart).inSeconds;
    final done = total <= 0 ? 1.0 : (now.difference(c.workStart).inSeconds / total).clamp(0.0, 1.0);
    final color = urgent ? AppColors.noGo : AppColors.go;
    final big = left.isNegative ? '${formatDuration(-left)} late' : formatDuration(Duration(minutes: left.inMinutes));
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(big, style: AppText.largeTitle.copyWith(fontSize: 52, color: urgent ? AppColors.noGo : AppColors.text)),
          ),
          Text(
            left.isNegative
                ? 'past "be down by"'
                : (urgent ? 'until you must be down' : 'left in your safe window'),
            style: AppText.subhead,
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: done, minHeight: 8, color: color, backgroundColor: AppColors.fill),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: Text('Started ${formatClock(c.workStart)}', style: AppText.subhead)),
            Text('Be down by ${formatClock(c.phoneDownBy)}', style: AppText.headline),
          ]),
        ],
      ),
    );
  }
}

/// "Task finished": shown after "I'm down safely".
class TaskFinishedScreen extends StatelessWidget {
  final CheckIn checkIn;

  const TaskFinishedScreen({super.key, required this.checkIn});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final c = checkIn;
    final out = c.checkedOutAt!;
    final margin = c.mustBeDownBy.difference(out);
    final marginText = margin.isNegative
        ? '${formatDuration(-margin)} after "be down by"'
        : '${formatDuration(Duration(minutes: margin.inMinutes))} before the window closed';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) app.closeFinished();
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LargeTitle('Task finished', subtitle: '${c.taskLabel} · ${c.siteLabel}', onLongPress: () => showDemoPanel(context)),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
                  decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
                  child: Column(children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: const BoxDecoration(color: AppColors.go, shape: BoxShape.circle),
                      child: const Icon(Icons.check, color: Colors.white, size: 40),
                    ),
                    const SizedBox(height: 12),
                    const Text('Down safely', style: AppText.title2),
                    const SizedBox(height: 4),
                    Text('${formatClock(out)} · $marginText', style: AppText.subhead, textAlign: TextAlign.center),
                  ]),
                ),
                const SizedBox(height: 12),
                StatusCard(
                  dot: AppColors.go,
                  title: app.room.phoneOnline ? 'Control room updated' : 'Check-out saved',
                  detail: app.room.phoneOnline
                      ? 'Your check-out is logged with the forecast you used.'
                      : 'It reaches the control room when the phone has data.',
                ),
                const Spacer(),
                PillButton('Back to plan', onPressed: app.closeFinished),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
