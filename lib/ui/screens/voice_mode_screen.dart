// Voice mode: talk to the assistant hands-free. It listens, thinks, speaks
// the answer, and listens again. Photos: pick one, or turn on the live
// camera so each question takes the current view along.

import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../../core/i18n.dart';
import 'package:provider/provider.dart';

import '../../ai/agent.dart';
import '../../ai/prompts.dart';
import '../../ai/voice.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import 'assistant_chat_screen.dart';

enum _Phase { starting, listening, thinking, speaking, muted, off }

class VoiceModeScreen extends StatefulWidget {
  const VoiceModeScreen({super.key});

  @override
  State<VoiceModeScreen> createState() => _VoiceModeScreenState();
}

class _VoiceModeScreenState extends State<VoiceModeScreen> {
  final _mic = VoiceInput();
  final _speaker = Speaker();
  late final AppState _app;
  _Phase _phase = _Phase.starting;
  String _heard = '';
  String _answer = '';
  CameraController? _camera;
  bool _cameraOn = false;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _mic.dispose();
    _speaker.stop();
    _camera?.dispose();
    _app.ai.unload();
    super.dispose();
  }

  void _set(_Phase p) {
    if (mounted) setState(() => _phase = p);
  }

  Future<void> _start() async {
    if (!_app.ai.available) {
      _answer = 'Voice mode needs the offline assistant. Download it in Settings → Offline assistant.';
      _set(_Phase.off);
      return;
    }
    if (!await VoiceInput.askPermission(context)) {
      _answer = 'Microphone not allowed.';
      _set(_Phase.off);
      return;
    }
    await _app.ai.ensureLoaded();
    await _listen();
  }

  Future<void> _listen() async {
    if (!mounted || _phase == _Phase.muted) return;
    await _mic.listen(_onUtterance);
    _set(_Phase.listening);
  }

  /// One spoken phrase → text → the agent → spoken answer.
  Future<void> _onUtterance(Uint8List pcm) async {
    if (_phase != _Phase.listening) return;
    _set(_Phase.thinking);
    await _mic.stop();
    final text = await _app.ai.transcribe(pcm);
    if (text == null || !mounted) {
      await _listen();
      return;
    }
    setState(() => _heard = text);
    await _handle(text);
  }

  Future<void> _handle(String text, {Uint8List? photo}) async {
    _set(_Phase.thinking);
    final agent = _app.assistant;
    final waiting = agent.waiting;
    String speak;
    if (waiting != null && photo == null && (hasKeyword(text, const ['yes', 'confirm', 'ok', 'okay', 'do it']) || hasKeyword(text, const ['no', 'cancel', 'stop']))) {
      final yes = !hasKeyword(text, const ['no', 'cancel', 'stop']);
      await agent.confirm(waiting, yes);
      speak = yes ? _firstLines(waiting.result?.text ?? 'Done.') : 'Cancelled.';
    } else {
      final image = photo ?? (_cameraOn ? await _frame() : null);
      final reply = await agent.send(text, image: image);
      speak = _spoken(reply);
    }
    if (!mounted) return;
    setState(() => _answer = speak);
    _set(_Phase.speaking);
    await _speaker.say(speak);
    await _listen();
  }

  /// What is read aloud: the answer, the engine's first lines, and the question to confirm.
  String _spoken(ChatMessage m) => [
        if (m.text.isNotEmpty && m.text != '…') m.text,
        if (m.result != null) _firstLines(m.result!.text),
        if (m.action != null && m.action!.confirmed == null) '${m.action!.summary}. Say yes to confirm, or no.',
      ].join(' ');

  String _firstLines(String text) => text.split('\n').take(2).join('. ');

  /// The current camera view as a JPEG.
  Future<Uint8List?> _frame() async {
    final c = _camera;
    if (c == null || !c.value.isInitialized) return null;
    try {
      return await (await c.takePicture()).readAsBytes();
    } on Object {
      return null;
    }
  }

  Future<void> _toggleCamera() async {
    if (_cameraOn) {
      await _camera?.dispose();
      setState(() {
        _camera = null;
        _cameraOn = false;
      });
      return;
    }
    try {
      final cams = await availableCameras();
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.medium, enableAudio: false);
      await c.initialize();
      if (!mounted) return;
      setState(() {
        _camera = c;
        _cameraOn = true;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _answer = 'Camera not available: $e');
    }
  }

  Future<void> _photo() async {
    final p = await pickPhoto(context);
    if (p == null) return;
    await _mic.stop();
    setState(() => _heard = '(photo) What is wrong here?');
    await _handle('What is wrong here?', photo: p);
  }

  Future<void> _askAboutView() async {
    final frame = await _frame();
    if (frame == null) return;
    await _mic.stop();
    setState(() => _heard = '(live view) What do you see?');
    await _handle('What do you see? Is there damage?', photo: frame);
  }

  Future<void> _toggleMute() async {
    if (_phase == _Phase.muted) {
      _phase = _Phase.listening;
      await _listen();
    } else {
      await _mic.stop();
      _set(_Phase.muted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final waiting = app.assistant.waiting;
    final (color, label) = switch (_phase) {
      _Phase.starting => (AppColors.grey, 'Loading the assistant…'),
      _Phase.listening => (AppColors.accent, _cameraOn ? 'Listening · the camera view goes with your question' : 'Listening…'),
      _Phase.thinking => (AppColors.delay, 'Thinking…'),
      _Phase.speaking => (AppColors.go, 'Speaking · microphone paused'),
      _Phase.muted => (AppColors.grey, 'Muted'),
      _Phase.off => (AppColors.grey, 'Voice is off'),
    };
    return Scaffold(
      backgroundColor: AppColors.lockScreen,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSizes.page),
          child: Column(
            children: [
              Row(children: [
                Text(t('Voice'), style: TextStyle(fontFamily: 'Inter', fontSize: 22, fontWeight: FontWeight.w700, color: Colors.white)),
                const Spacer(),
                Text('AI outputs ${app.ai.outputs} · rejected ${app.ai.rejected}', style: AppText.caption.copyWith(color: Colors.white54)),
              ]),
              const SizedBox(height: 12),
              Expanded(
                child: _cameraOn && _camera != null
                    ? Stack(children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: SizedBox.expand(child: FittedBox(fit: BoxFit.cover, child: SizedBox(
                            width: _camera!.value.previewSize?.height ?? 480,
                            height: _camera!.value.previewSize?.width ?? 640,
                            child: CameraPreview(_camera!),
                          ))),
                        ),
                        Positioned(
                          bottom: 12,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: FilledButton.icon(
                              onPressed: _phase == _Phase.thinking ? null : _askAboutView,
                              icon: const Icon(Icons.center_focus_strong),
                              label: Text(t('Ask about this view')),
                            ),
                          ),
                        ),
                      ])
                    : Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          width: _phase == _Phase.listening ? 170 : 140,
                          height: _phase == _Phase.listening ? 170 : 140,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.25),
                            shape: BoxShape.circle,
                            border: Border.all(color: color, width: 4),
                          ),
                          child: Icon(
                            _phase == _Phase.speaking ? Icons.volume_up : (_phase == _Phase.muted ? Icons.mic_off : Icons.mic),
                            size: 64,
                            color: Colors.white,
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 12),
              Text(t(label), style: AppText.headline.copyWith(color: color == AppColors.grey ? Colors.white70 : color)),
              const SizedBox(height: 8),
              if (_heard.isNotEmpty) Text('You: $_heard', textAlign: TextAlign.center, style: AppText.subhead.copyWith(color: Colors.white70)),
              if (_answer.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_answer, textAlign: TextAlign.center, maxLines: 6, overflow: TextOverflow.ellipsis, style: AppText.body.copyWith(color: Colors.white)),
                ),
              if (waiting != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    FilledButton(onPressed: () => _handle('yes'), child: Text(t('Confirm'))),
                    const SizedBox(width: 12),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: () => _handle('no'),
                      child: Text(t('Cancel')),
                    ),
                  ]),
                ),
              const SizedBox(height: 16),
              // Photo · live camera · mute · end.
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                _RoundButton(icon: Icons.add_a_photo_outlined, label: 'Photo', onTap: _phase == _Phase.off ? null : _photo),
                _RoundButton(
                  icon: _cameraOn ? Icons.videocam : Icons.videocam_outlined,
                  label: _cameraOn ? 'Camera on' : 'Live camera',
                  active: _cameraOn,
                  onTap: _phase == _Phase.off ? null : _toggleCamera,
                ),
                _RoundButton(
                  icon: _phase == _Phase.muted ? Icons.mic_off : Icons.mic,
                  label: _phase == _Phase.muted ? 'Unmute' : 'Mute',
                  active: _phase == _Phase.muted,
                  onTap: _phase == _Phase.off || _phase == _Phase.starting ? null : _toggleMute,
                ),
                _RoundButton(icon: Icons.call_end, label: 'End', color: AppColors.noGo, onTap: () => Navigator.of(context).pop()),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final Color? color;

  const _RoundButton({required this.icon, required this.label, required this.onTap, this.active = false, this.color});

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Material(
          color: color ?? (active ? Colors.white : Colors.white24),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Icon(icon, color: active ? AppColors.lockScreen : Colors.white, size: 28),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(t(label), style: AppText.caption.copyWith(color: Colors.white70)),
      ]);
}
