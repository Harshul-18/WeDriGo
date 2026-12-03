import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/ai_tasks.dart';
import '../../ai/interfaces.dart';
import '../../ai/on_device_ai.dart';
import '../../ai/prompts.dart';
import '../../ai/voice.dart';
import '../../core/format.dart';
import '../../core/i18n.dart';
import '../../data/control_room.dart';
import '../../data/people.dart';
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
  if (!ok && context.mounted) showToast(context, t('Call {number}', {'number': number}));
}

/// The task in progress, full screen, without the tab bar. The app reopens
/// here until the technician checks out.
class ActiveTaskScreen extends StatefulWidget {
  const ActiveTaskScreen({super.key});

  @override
  State<ActiveTaskScreen> createState() => _ActiveTaskScreenState();
}

class _ActiveTaskScreenState extends State<ActiveTaskScreen> {
  final HandsFreeConfirmation _volume = VolumeUpPress();
  Timer? _timer;
  DateTime? _lastRing;
  bool _listening = false;

  static const _ringEvery = Duration(seconds: 25);

  // Voice during an alert: speak, listen up to 5 minutes, repeat every 20 s.
  // No microphone and no model during the work timer itself.
  final _mic = VoiceInput();
  final _speaker = Speaker();
  late final OnDeviceAi _ai;
  DateTime? _voiceFor; // the alert (its start time) the voice is handling
  DateTime? _voiceStarted; // real time
  DateTime? _lastSpoken;
  bool _hearing = false;
  bool _voiceOn = false;

  static const _voiceFor5 = Duration(minutes: 5);
  static const _repeatEvery = Duration(seconds: 20);

  @override
  void initState() {
    super.initState();
    _ai = context.read<AppState>().ai;
    // Updates the countdown and rings while an alert waits for "OK".
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _everySecond());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _volume.stop();
    _mic.dispose();
    _speaker.stop();
    _ai.unload();
    super.dispose();
  }

  /// What is spoken: the template, plus the reason of a forecast change.
  String _alertSentence(CheckIn c) {
    final text = c.alertText ?? '';
    final reason = text.startsWith('Climb-down') ? null : text;
    return sayClimbDown(formatClock(c.phoneDownBy), reason: reason);
  }

  Future<void> _startVoice(CheckIn c) async {
    _voiceFor = c.alertSince;
    _voiceStarted = DateTime.now();
    _lastSpoken = DateTime.now();
    _voiceOn = true;
    // The microphone only when the assistant is there; speech always.
    if (_ai.available && await VoiceInput.askPermission(context) && await _ai.ensureLoaded()) {
      await _mic.listen(_heard);
    }
    await _speaker.say(_alertSentence(c), mic: _mic);
  }

  Future<void> _stopVoice() async {
    _voiceOn = false;
    _voiceStarted = null;
    await _mic.stop();
    await _ai.unload();
  }

  /// One reply: problem words first, then confirm words, then the model.
  Future<void> _heard(Uint8List pcm) async {
    if (_hearing || !_voiceOn) return;
    _hearing = true;
    final app = context.read<AppState>();
    final text = await _ai.transcribe(pcm);
    final reply = text == null ? const AlarmReply(AlarmIntent.unclear) : await classifyAlarm(text, _ai);
    _hearing = false;
    final c = app.myActive;
    if (!mounted || c == null || !_voiceOn) return;
    final downBy = formatClock(c.phoneDownBy);
    switch (reply.intent) {
      case AlarmIntent.problem:
        await _stopVoice();
        await app.reportProblem(text ?? '');
        await _speaker.say(saySupervisorAlerted);
      case AlarmIntent.confirm:
        await _stopVoice();
        await app.confirmAlert();
        await _speaker.say(sayThanks(downBy));
      case AlarmIntent.moreTime:
        await _stopVoice();
        final holds = await app.askMoreTime(reply.minutes);
        await _speaker.say(holds ? sayMoreTimeOk(downBy) : sayNoMoreTime(downBy));
      case AlarmIntent.unclear:
        break; // the sentence repeats every 20 s
    }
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
      if (_voiceFor != c.alertSince) {
        _startVoice(c);
      } else if (_voiceOn) {
        final started = _voiceStarted, spoken = _lastSpoken;
        if (started != null && DateTime.now().difference(started) >= _voiceFor5) {
          _stopVoice(); // the normal escalation takes over
        } else if (!_hearing && spoken != null && DateTime.now().difference(spoken) >= _repeatEvery) {
          _lastSpoken = DateTime.now();
          _speaker.say(_alertSentence(c), mic: _mic);
        }
      }
    } else {
      _lastRing = null;
      if (_listening) {
        _listening = false;
        _volume.stop();
      }
      if (_voiceOn) _stopVoice(); // confirmed with the button or the volume key
      // Load the model about a minute before the alarm, if the app is open.
      final untilAlarm = c?.climbDownAt.difference(app.clock.now);
      final foreground = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      if (untilAlarm != null && untilAlarm > Duration.zero && untilAlarm <= const Duration(minutes: 1) && foreground) {
        if (_ai.available && !_ai.loaded) _ai.ensureLoaded();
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
        StatusCard(dot: AppColors.go, title: 'Back online', detail: t('Forecast updated at {time}.', {'time': formatClock(c.forecastCheckedAt)})),
        if (c.smsSentAt != null)
          StatusCard(
            dot: AppColors.delay,
            title: t('1 alert came by SMS at {time}', {'time': formatClock(c.smsSentAt!)}),
            detail: '${c.smsText} ${t(c.smsRepliedAt != null ? 'You replied OK.' : 'Not answered yet.')}',
          ),
      ],
      _Countdown(checkIn: c, now: now, urgent: urgent),
      if (ringing)
        c.alarmRung && c.alertText!.startsWith('Climb-down')
            ? const StatusCard(dot: AppColors.accent, title: 'Climb-down alarm', detail: 'Rings and vibrates until you confirm.')
            : StatusCard(
                dot: AppColors.delay,
                title: offline ? 'Alert came by SMS' : t('{name} informed', {'name': siteManagerOf(app.profile).name}),
                detail: offline ? 'Reply OK to the SMS, or confirm here.' : 'The control room sees the new alert.',
              )
      else if (confirmed)
        StatusCard(
          dot: AppColors.delay,
          title: 'Climbing down',
          detail: t('{name} informed (simulated). Reminder at {time}.', {
            'name': siteManagerOf(app.profile).name,
            'time': formatClock(c.phoneDownBy.subtract(const Duration(minutes: 5))),
          }),
        )
      else if (offline) ...[
        StatusCard(
          dot: AppColors.delay,
          title: t('Forecast is {age} old', {'age': formatDuration(now.difference(c.forecastCheckedAt))}),
          detail: t('Saved at {time}. The climb-down alarm still works offline.', {'time': formatClock(c.forecastCheckedAt)}),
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
          detail: t('Forecast checked at {time}. You get an alert if it changes.', {'time': formatClock(c.forecastCheckedAt)}),
        ),
        StatusCard(
          dot: AppColors.accent,
          title: 'Climb-down alarm at ${formatClock(c.climbDownAt)}',
          detail: 'Rings and vibrates until you confirm.',
        ),
      ],
      if (c.escalated && ringing)
        StatusCard(
          dot: AppColors.noGo,
          title: t('{name} alerted', {'name': siteManagerOf(app.profile).name}),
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
                        LargeTitle('Active task', subtitle: '${t(c.taskLabel)} · ${c.siteLabel}', onLongPress: () => showDemoPanel(context)),
                        const SizedBox(height: 12),
                        if (ringing) ...[_AlertBanner(text: c.alertText ?? ''), const SizedBox(height: 12)],
                        if (offline) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(color: AppColors.fill, borderRadius: BorderRadius.circular(12)),
                            child: Text(t('No data signal · alerts come by SMS'),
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
                          Text(
                            _voiceOn && _mic.active
                                ? t("Listening… say 'OK' or press volume up.")
                                : t('Hands busy? Press volume up.'),
                            style: AppText.footnote,
                          ),
                        ] else
                          PillButton("I'm down safely", onPressed: app.finishTask),
                        PillButton(
                          t('Call {name}', {'name': siteManagerOf(app.profile).name}),
                          style: PillStyle.plain,
                          onPressed: app.profile!.managerPhone.isEmpty
                              ? null
                              : () => callNumber(context, app.profile!.managerPhone),
                        ),
                        if (!ringing)
                          TextLink('Ask the assistant (photo, help, time left)', onTap: () {
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AssistantChatScreen(pushed: true)));
                          }),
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
              Expanded(child: Text(t('Start climbing down now'), style: AppText.title3.copyWith(color: Colors.white))),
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
    final big = left.isNegative ? t('{time} late', {'time': formatDuration(-left)}) : formatDuration(Duration(minutes: left.inMinutes));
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
                ? t('past "be down by"')
                : t(urgent ? 'until you must be down' : 'left in your safe window'),
            style: AppText.subhead,
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: done, minHeight: 8, color: color, backgroundColor: AppColors.fill),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: Text(t('Started {time}', {'time': formatClock(c.workStart)}), style: AppText.subhead)),
            const SizedBox(width: 8),
            Flexible(
              child: Text(t('Be down by {time}', {'time': formatClock(c.phoneDownBy)}),
                  textAlign: TextAlign.right, style: AppText.headline),
            ),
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
        ? t('{time} after "be down by"', {'time': formatDuration(-margin)})
        : t('{time} before the window closed', {'time': formatDuration(Duration(minutes: margin.inMinutes))});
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
                LargeTitle('Task finished', subtitle: '${t(c.taskLabel)} · ${c.siteLabel}', onLongPress: () => showDemoPanel(context)),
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
                    Text(t('Down safely'), style: AppText.title2),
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
