import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../data/control_room.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../../l10n/tr.dart';

/// A simulated SMS on the lock screen. No real SMS is sent in this demo.
class LockScreenSms extends StatelessWidget {
  final CheckIn checkIn;

  const LockScreenSms({super.key, required this.checkIn});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final now = app.clock.now;
    final day = siteDay(now);
    return Material(
      color: AppColors.lockScreen,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSizes.page),
          child: Column(
            children: [
              const SizedBox(height: 24),
              Text('${formatWeekday(day)} ${day.day} ${formatDate(day).split(' ').last}',
                  style: AppText.title3.copyWith(color: Colors.white70)),
              Text(formatClock(now),
                  style: const TextStyle(fontFamily: 'Inter', fontSize: 84, fontWeight: FontWeight.w700, color: Colors.white)),
              const SizedBox(height: 24),
              GestureDetector(
                onTap: () {
                  app.openedSms(checkIn.smsSentAt!);
                  Navigator.of(context, rootNavigator: true)
                      .push(MaterialPageRoute(builder: (_) => const SmsThreadScreen()));
                },
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: const Color(0xFFDCDCE0), borderRadius: BorderRadius.circular(22)),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(color: AppColors.go, borderRadius: BorderRadius.circular(9)),
                        child: const Icon(Icons.chat_bubble, color: Colors.white, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(child: Text(tr('WeDriGo Alerts'), style: AppText.headline)),
                              Text('now', style: AppText.footnote),
                            ]),
                            const SizedBox(height: 2),
                            Text(checkIn.smsText ?? '', style: AppText.callout),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              Text(tr('Simulated SMS · tap the message to reply'),
                  style: TextStyle(fontFamily: 'Inter', fontSize: 14, color: Colors.white70)),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// The simulated SMS conversation, where the technician replies "OK".
class SmsThreadScreen extends StatefulWidget {
  const SmsThreadScreen({super.key});

  @override
  State<SmsThreadScreen> createState() => _SmsThreadScreenState();
}

class _SmsThreadScreenState extends State<SmsThreadScreen> {
  final _reply = TextEditingController(text: 'OK');

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _send(AppState app) async {
    if (_reply.text.trim().toUpperCase() != 'OK') {
      showToast(context, tr('Reply OK to confirm you are climbing down.'));
      return;
    }
    await app.replySmsOk();
    _reply.clear();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    CheckIn? c = app.myActive;
    for (final x in app.room.checkIns) {
      if (c == null && x.smsSentAt != null && !x.simulated) c = x;
    }
    if (c == null || c.smsSentAt == null) {
      return Scaffold(body: SafeArea(child: BackLink(tr('Back'))));
    }
    final replied = c.smsRepliedAt != null;
    return Scaffold(
      backgroundColor: AppColors.card,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSizes.page),
              child: Row(children: [
                BackLink(tr('Back')),
                const Spacer(),
                Column(children: [
                  const CircleAvatar(
                    radius: 24,
                    backgroundColor: AppColors.grey,
                    child: Text('W', style: TextStyle(fontFamily: 'Inter', fontSize: 22, color: Colors.white)),
                  ),
                  const SizedBox(height: 4),
                  Text(tr('WeDriGo Alerts'), style: AppText.footnote.copyWith(color: AppColors.text)),
                ]),
                const Spacer(),
                const SizedBox(width: 60),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(AppSizes.page),
                children: [
                  Text(trf('Simulated SMS · Today {0}', [formatClock(c.smsSentAt!)]),
                      textAlign: TextAlign.center, style: AppText.caption),
                  const SizedBox(height: 8),
                  _Bubble(trf('WeDriGo: {0}', [c.smsText]), incoming: true),
                  if (replied) ...[
                    const _Bubble('OK', incoming: false),
                    Align(alignment: Alignment.centerRight, child: Text(tr('Delivered'), style: AppText.caption)),
                    _Bubble(tr('Thanks. Your supervisor has been told you are climbing down.'), incoming: true),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 4, AppSizes.page, 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _reply,
                    enabled: !replied,
                    style: AppText.body,
                    onSubmitted: (_) => _send(app),
                    decoration: InputDecoration(
                      hintText: tr('Text Message'),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: const BorderSide(color: AppColors.separator),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: replied ? null : () => _send(app),
                  style: IconButton.styleFrom(backgroundColor: AppColors.accent),
                  icon: const Icon(Icons.arrow_upward, color: Colors.white),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final bool incoming;

  const _Bubble(this.text, {required this.incoming});

  @override
  Widget build(BuildContext context) => Align(
        alignment: incoming ? Alignment.centerLeft : Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.72),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: incoming ? const Color(0xFFE9E9EB) : AppColors.accent,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(text, style: AppText.body.copyWith(color: incoming ? AppColors.text : Colors.white)),
        ),
      );
}
