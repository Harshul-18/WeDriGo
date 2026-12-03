// The Assistant tab: a chat with the on-device agent (lib/ai/agent.dart).
// Type, dictate with the mic, attach a photo, or open voice mode.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../ai/agent.dart';
import '../../ai/voice.dart';
import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import 'ai_inspector_screen.dart';
import 'result_screen.dart';
import 'voice_mode_screen.dart';

/// Asks for a photo from the camera or the gallery, made small for the model.
Future<Uint8List?> pickPhoto(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_camera_outlined),
          title: const Text('Take a photo'),
          onTap: () => Navigator.of(context).pop(ImageSource.camera),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: const Text('Choose from gallery'),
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

  /// Opens the engine's result screen for a weather check.
  void _open(BuildContext context, AppState app, ToolResult r) {
    final check = r.check;
    if (check == null) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ResultScreen(result: check, forManager: app.role == Role.manager, backLabel: 'Assistant'),
    ));
  }

  List<String> _examples(AppState app) => app.role == Role.manager
      ? const [
          'Best days for a blade replacement at Natenstedt',
          'Schedule a crane operation at Suderdeich tomorrow',
          'Who is free tomorrow?',
          'What is planned this week?',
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
    final status = agent.usesTools
        ? 'AI · ${agent.backend.label} · tool calling (test build)'
        : app.ai.enabled && !agent.backend.ready
        ? 'Keyword mode · ${agent.backend.provider.configured ? 'pick a model' : 'no ${agent.backend.provider.keyName} in .env'} (AI inspector)'
        : app.ai.available
        ? (app.ai.loaded ? 'Offline AI ready · loaded' : 'Offline AI ready')
        : 'Keyword mode · download the assistant in Settings for photos and voice';

    return Scaffold(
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
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    // Shrinks with "…" on narrow phones instead of overflowing.
                    Flexible(
                      child: TextButton.icon(
                        icon: const Icon(Icons.manage_search, size: 18),
                        label: Text(
                          agent.log.lastDone == null
                              ? 'AI inspector'
                              : 'AI inspector · ${agent.log.exchanges.length} calls · ${agent.log.lastDone!.promptTokens} tokens',
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AiInspectorScreen())),
                      ),
                    ),
                    if (agent.messages.isNotEmpty)
                      TextButton.icon(
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('New chat'),
                        onPressed: agent.busy ? null : agent.clear,
                      ),
                  ]),
                  if (agent.messages.isEmpty) ...[
                    const SectionHeader('Try'),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final e in _examples(app))
                        ActionChip(label: Text(e, style: AppText.subhead.copyWith(color: AppColors.accent)), onPressed: () => _send(app, e)),
                    ]),
                    const SizedBox(height: 12),
                    Text(
                      app.role == Role.manager
                          ? 'Photo of damage? Attach it and the assistant drafts the repair job for you to confirm.'
                          : 'Photo of damage? Attach it: the assistant suggests what it is and drafts a report for your manager.',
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
                  const Expanded(child: Text('Photo attached', style: AppText.footnote)),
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
                  tooltip: 'Photo',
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
                  IconButton(tooltip: 'Send', icon: const Icon(Icons.send, color: AppColors.accent), onPressed: () => _send(app))
                else
                  IconButton(
                    tooltip: 'Voice mode',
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
            m.aiText ? _AnswerText(m.text) : Text(m.text, style: AppText.body),
          if (m.aiText && m.text != '…')
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('AI suggestion - check before acting', style: AppText.caption),
            ),
          // Without AI text (keyword mode) the engine output is the answer and
          // stays open; with an AI answer it is folded away under the toggle.
          // Keyword mode: each engine answer is shown, with its own button.
          if (!m.aiText && m.text != '…')
            for (final result in m.results) ...[
              const SizedBox(height: 8),
              _EngineCard(result.text),
              if (result.check != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(onPressed: () => onOpen(result), child: const Text('Open the result')),
                ),
            ]
          // AI answer: one button, for the first check. The AI may check several
          // times (other start times or days); those are in the folded details.
          else if (m.results.where((r) => r.check != null).firstOrNull case final first?)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => onOpen(first), child: const Text('Open the result')),
            ),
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
          if (m.aiText && m.text != '…' && (m.results.isNotEmpty || m.trace.isNotEmpty))
            _Details(key: ObjectKey(m), results: m.results, trace: m.trace, onOpen: onOpen)
          else if (m.trace.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('🔧 ${m.trace.join(' · ')}', style: AppText.caption),
            ),
        ]),
      ),
    );
  }
}

/// An AI answer: "- " lines become a list with a dot per point, and a short
/// lead phrase before ": " ("12:00 won't work: ...") is bold. Other lines
/// stay plain text.
class _AnswerText extends StatelessWidget {
  final String text;

  const _AnswerText(this.text);

  static final _bullet = RegExp(r'^\s*(?:[-•*]|\d+[.)])\s+');

  /// "Lead: rest" with the lead in bold, when the lead is short.
  static TextSpan _span(String line) {
    final i = line.indexOf(': ');
    if (i > 0 && i <= 40) {
      return TextSpan(children: [
        TextSpan(text: line.substring(0, i + 1), style: AppText.body.copyWith(fontWeight: FontWeight.w600)),
        TextSpan(text: line.substring(i + 1), style: AppText.body),
      ]);
    }
    return TextSpan(text: line, style: AppText.body);
  }

  @override
  Widget build(BuildContext context) {
    final lines = [for (final l in text.split('\n')) if (l.trim().isNotEmpty) l.trimRight()];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (i, line) in lines.indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
          child: _bullet.hasMatch(line)
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.only(top: 9, right: 10, left: 2),
                    decoration: const BoxDecoration(color: AppColors.accent, shape: BoxShape.circle),
                  ),
                  Expanded(child: Text.rich(_span(line.replaceFirst(_bullet, '')))),
                ])
              : Text.rich(_span(line)),
        ),
    ]);
  }
}

/// The engine's own text for one tool answer.
class _EngineCard extends StatelessWidget {
  final String text;

  const _EngineCard(this.text);

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: AppText.callout),
      );
}

/// Folded by default under an AI answer: the engine output and the tools the
/// AI called. Tap the row to open or close it.
class _Details extends StatefulWidget {
  final List<ToolResult> results;
  final List<String> trace;
  final ValueChanged<ToolResult> onOpen;

  const _Details({super.key, required this.results, required this.trace, required this.onOpen});

  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.results.isEmpty ? 'Tools used' : 'Engine output and tools';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _open = !_open),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(_open ? Icons.expand_less : Icons.expand_more, size: 18, color: AppColors.secondary),
            const SizedBox(width: 4),
            Text(label, style: AppText.caption),
          ]),
        ),
      ),
      if (_open) ...[
        for (final r in widget.results) ...[
          _EngineCard(r.text),
          // With several checks, each one opens from here.
          if (r.check != null && widget.results.where((x) => x.check != null).length > 1)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => widget.onOpen(r), child: const Text('Open this result')),
            ),
          const SizedBox(height: 6),
        ],
        if (widget.trace.isNotEmpty) Text('🔧 ${widget.trace.join(' · ')}', style: AppText.caption),
      ],
    ]);
  }
}
