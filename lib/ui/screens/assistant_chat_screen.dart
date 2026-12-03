// The Assistant tab: a chat with the on-device agent (lib/ai/agent.dart).
// Type, dictate with the mic, attach a photo, or open voice mode.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../core/i18n.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../ai/agent.dart';
import '../../ai/groq_explanation.dart' show groqConfigured;
import '../../ai/on_device_ai.dart' show AiStatus;
import '../../ai/voice.dart';
import '../../core/format.dart';
import '../../core/rules.dart';
import '../../data/repositories.dart' show DamageReport;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import 'result_screen.dart';
import 'voice_mode_screen.dart';
import 'week_planner_screens.dart';

/// Asks for a photo from the camera or the gallery, made small for the model.
Future<Uint8List?> pickPhoto(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_camera_outlined),
          title: Text(t('Take a photo')),
          onTap: () => Navigator.of(context).pop(ImageSource.camera),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: Text(t('Choose from gallery')),
          onTap: () => Navigator.of(context).pop(ImageSource.gallery),
        ),
      ]),
    ),
  );
  if (source == null) return null;
  final file = await ImagePicker().pickImage(source: source, maxWidth: 1024, maxHeight: 1024, imageQuality: 80);
  return file?.readAsBytes();
}

class AssistantChatScreen extends StatefulWidget {
  /// Shown with a back link when opened from the active task.
  final bool pushed;

  const AssistantChatScreen({super.key, this.pushed = false});

  @override
  State<AssistantChatScreen> createState() => _AssistantChatScreenState();
}

class _AssistantChatScreenState extends State<AssistantChatScreen> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final _mic = VoiceInput();
  Uint8List? _photo;
  bool _recording = false;
  bool _transcribing = false;

  @override
  void dispose() {
    _mic.dispose();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });

  Future<void> _send(AppState app, [String? text]) async {
    final message = (text ?? _text.text).trim();
    final photo = _photo;
    if (message.isEmpty && photo == null) return;
    _text.clear();
    setState(() => _photo = null);
    _toBottom();
    await app.assistant.send(message.isEmpty ? 'What is wrong here?' : message, image: photo);
    _toBottom();
  }

  /// Tap to dictate, tap again to stop (30 s at most). The text lands in the field.
  Future<void> _toggleMic(AppState app) async {
    if (_recording) {
      final pcm = await _mic.stopRecording();
      setState(() {
        _recording = false;
        _transcribing = true;
      });
      final text = await app.ai.transcribe(pcm);
      if (!mounted) return;
      setState(() => _transcribing = false);
      if (text == null) {
        showToast(context, 'Nothing heard. Try again or type.');
      } else {
        _text.text = text;
      }
      return;
    }
    if (!app.ai.available) {
      showToast(context, 'Voice needs the offline assistant (Settings → Offline assistant).');
      return;
    }
    if (!await VoiceInput.askPermission(context)) return;
    final ok = await _mic.startRecording(onLimit: () => _toggleMic(app));
    if (mounted) setState(() => _recording = ok);
  }

  void _open(BuildContext context, AppState app, ToolResult r) {
    final check = r.check;
    final Widget screen;
    if (check != null) {
      screen = ResultScreen(result: check, forManager: app.role == Role.manager, backLabel: 'Assistant');
    } else if (r.open == 'schedule' && app.weekPlan != null) {
      screen = const WeekScheduleScreen();
    } else {
      screen = const WeekJobsScreen();
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  List<String> _examples(AppState app) => app.role == Role.manager
      ? const [
          'Best days for a blade replacement at Natenstedt',
          'Draft a crane operation at Suderdeich',
          'Sara is off on Wednesday',
          'Plan the week',
          'Who is on a turbine now?',
        ]
      : const [
          'Can I do a tower inspection at Leiferde tomorrow?',
          'What are my jobs?',
          'How long until I must be down?',
        ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final agent = app.assistant;
    final status = app.ai.onGroq
        ? (app.ai.status == AiStatus.ready
            ? 'Online AI (Groq) · switches to offline AI without internet'
            : 'Online AI (Groq) · download the offline AI in Settings for no internet')
        : app.ai.available && groqConfigured
        ? 'No internet · offline AI on the phone'
        : app.ai.available
        ? (app.ai.loaded ? 'Offline AI ready · loaded' : 'Offline AI ready')
        : 'Keyword mode · download the assistant in Settings for photos and voice';

    return Scaffold(
      // The tab screen around it already makes room for the keyboard.
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 16),
                children: [
                  if (widget.pushed) const BackLink('Task'),
                  LargeTitle('Assistant', subtitle: status),
                  if (app.role == Role.manager && app.myDamageReports.isNotEmpty) ...[
                    SectionHeader('Damage reports (${app.myDamageReports.length})'),
                    for (final r in app.myDamageReports.take(3))
                      _ReportCard(
                        report: r,
                        onOpen: () {
                          app.markDamageReportsSeen();
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const WeekJobsScreen()));
                        },
                      ),
                    const SizedBox(height: 8),
                  ],
                  if (agent.messages.isEmpty) ...[
                    const SectionHeader('Try'),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final e in _examples(app))
                        ActionChip(label: Text(e, style: AppText.subhead.copyWith(color: AppColors.accent)), onPressed: () => _send(app, e)),
                    ]),
                    const SizedBox(height: 12),
                    Text(
                      app.role == Role.manager
                          ? 'Photo of a finished repair? Attach it for a "repair done?" note. '
                              'Photo of a crane or vessel booking sheet? The assistant checks the weather on each booked day.'
                          : 'Photo of damage? Attach it: the assistant suggests what it is and sends a report to your manager. '
                              'Photo of the sky before climbing? It compares what you see with the forecast.',
                      style: AppText.footnote,
                    ),
                  ],
                  for (final m in agent.messages) _Bubble(message: m, onOpen: (r) => _open(context, app, r)),
                ],
              ),
            ),
            if (_photo != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSizes.page, 0, AppSizes.page, 6),
                child: Row(children: [
                  ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(_photo!, width: 56, height: 56, fit: BoxFit.cover)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(t('Photo attached'), style: AppText.footnote)),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _photo = null)),
                ]),
              ),
            // The input bar: photo, text, mic, voice mode.
            Container(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              decoration: const BoxDecoration(
                color: AppColors.card,
                border: Border(top: BorderSide(color: AppColors.separator, width: 0.5)),
              ),
              child: Row(children: [
                IconButton(
                  tooltip: t('Photo'),
                  icon: const Icon(Icons.add_a_photo_outlined, color: AppColors.accent),
                  onPressed: () async {
                    final p = await pickPhoto(context);
                    if (p != null) setState(() => _photo = p);
                  },
                ),
                Expanded(
                  child: TextField(
                    controller: _text,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(app),
                    onChanged: (_) => setState(() {}),
                    style: AppText.body,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.background,
                      hintText: _recording
                          ? 'Listening… tap ■ to stop'
                          : _transcribing
                              ? 'Writing down…'
                              : 'Ask the assistant',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _recording ? 'Stop' : 'Dictate',
                  icon: Icon(_recording ? Icons.stop_circle : Icons.mic_none, color: _recording ? AppColors.noGo : AppColors.accent),
                  onPressed: _transcribing ? null : () => _toggleMic(app),
                ),
                if (agent.busy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else if (_text.text.isNotEmpty || _photo != null)
                  IconButton(tooltip: t('Send'), icon: const Icon(Icons.send, color: AppColors.accent), onPressed: () => _send(app))
                else
                  IconButton(
                    tooltip: t('Voice mode'),
                    icon: const Icon(Icons.graphic_eq, color: AppColors.accent),
                    onPressed: () => Navigator.of(context, rootNavigator: true)
                        .push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const VoiceModeScreen())),
                  ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

/// One chat message: the text, an engine answer, a Confirm card, the tool trace.
class _Bubble extends StatelessWidget {
  final ChatMessage message;
  final ValueChanged<ToolResult> onOpen;

  const _Bubble({required this.message, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final m = message;
    final agent = context.read<AppState>().assistant;
    if (m.fromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(top: 10, left: 48),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (m.image != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(m.image!, width: 200, fit: BoxFit.cover)),
              ),
            if (m.text.isNotEmpty) Text(m.text, style: AppText.body.copyWith(color: Colors.white)),
          ]),
        ),
      );
    }
    final action = m.action;
    final result = m.result;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 10, right: 32),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (m.text == '…')
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
          else if (m.text.isNotEmpty)
            Text(m.text, style: AppText.body),
          if (m.aiText && m.text != '…')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(t('AI suggestion · a person checks before acting'), style: AppText.caption),
            ),
          if (result != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(12)),
              child: Text(result.text, style: AppText.callout),
            ),
            if (result.check != null || result.open != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => onOpen(result),
                  child: Text(result.check != null
                      ? 'Open the result'
                      : result.open == 'schedule'
                          ? 'Open the schedule'
                          : 'Open Jobs this week'),
                ),
              ),
          ],
          if (action != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.accentTint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(action.summary, style: AppText.callout),
                const SizedBox(height: 6),
                if (action.confirmed == null)
                  Row(children: [
                    Expanded(child: PillButton('Confirm', onPressed: () => agent.confirm(m, true))),
                    const SizedBox(width: 8),
                    Expanded(child: PillButton('Cancel', style: PillStyle.plain, onPressed: () => agent.confirm(m, false))),
                  ])
                else
                  Text(action.confirmed! ? 'Confirmed' : 'Cancelled', style: AppText.footnote),
              ]),
            ),
          ],
          if (m.trace.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('🔧 ${m.trace.join(' · ')}', style: AppText.caption),
            ),
        ]),
      ),
    );
  }
}

/// A technician's damage report on the manager's Assistant tab: who, what,
/// where, when, the photo, and the drafted repair job.
class _ReportCard extends StatelessWidget {
  final DamageReport report;
  final VoidCallback onOpen;

  const _ReportCard({required this.report, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final r = report;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppSizes.cardRadius),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (r.photo != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(base64Decode(r.photo!), width: 64, height: 64, fit: BoxFit.cover),
                ),
              if (r.photo != null) const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (!r.seen)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: AppColors.noGo, borderRadius: BorderRadius.circular(6)),
                        child: Text('NEW', style: AppText.caption.copyWith(color: Colors.white)),
                      ),
                    Expanded(child: Text(r.summary, style: AppText.headline)),
                  ]),
                  const SizedBox(height: 2),
                  Text('${r.technician} · ${r.siteLabel} · ${formatDate(r.sentAt)} ${formatClock(r.sentAt)}',
                      style: AppText.footnote),
                  Text(
                    r.taskLabel == null ? 'You decide the repair.' : 'Draft job: ${r.taskLabel}. Tap to plan it.',
                    style: AppText.footnote.copyWith(color: AppColors.accent),
                  ),
                  if (r.repairNote != null) Text(r.repairNote!, style: AppText.footnote),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
