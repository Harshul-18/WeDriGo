import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/ai_tasks.dart';
import '../../ai/interfaces.dart';
import '../../ai/voice.dart';
import '../../core/format.dart';
import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';
import '../../core/i18n.dart';

/// Fills the form instantly while typing. "Understand" asks the on-device
/// model (when downloaded) and falls back to this.
const FormFiller formFiller = RuleFormFiller();

Future<void> showDescribeSheet(BuildContext context) =>
    showAppSheet<void>(context, (_) => const _DescribeSheet(), tall: true);

class _DescribeSheet extends StatefulWidget {
  const _DescribeSheet();

  @override
  State<_DescribeSheet> createState() => _DescribeSheetState();
}

class _DescribeSheetState extends State<_DescribeSheet> {
  final _text = TextEditingController();
  final _mic = VoiceInput();
  FormGuess _guess = const FormGuess();
  bool _recording = false;
  bool _thinking = false;

  @override
  void dispose() {
    _mic.dispose();
    _text.dispose();
    super.dispose();
  }

  void _understand(AppState app) {
    setState(() {
      _guess = formFiller.fill(_text.text, rules: app.rules, today: app.clock.today, role: app.role);
    });
  }

  /// The "Understand" button: the on-device model, checked, else the rules.
  Future<void> _understandWithAi(AppState app) async {
    if (_text.text.trim().isEmpty) return;
    setState(() => _thinking = true);
    final g = await GemmaFormFiller(app.ai).fill(_text.text, rules: app.rules, today: app.clock.today, role: app.role);
    await app.ai.unload();
    if (!mounted) return;
    setState(() {
      _guess = g;
      _thinking = false;
    });
  }

  /// Tap to start, tap to stop (30 s at most).
  Future<void> _toggleMic(AppState app) async {
    if (_recording) {
      final pcm = await _mic.stopRecording();
      setState(() {
        _recording = false;
        _thinking = true;
      });
      final text = await app.ai.transcribe(pcm);
      if (!mounted) return;
      if (text == null) {
        setState(() => _thinking = false);
        await app.ai.unload();
        if (mounted) showToast(context, 'Nothing heard. Try again or type.');
        return;
      }
      _text.text = text;
      await _understandWithAi(app);
      return;
    }
    if (!await VoiceInput.askPermission(context)) return;
    final ok = await _mic.startRecording(onLimit: () => _toggleMic(app));
    if (mounted) setState(() => _recording = ok);
  }

  /// Puts what was understood into the Plan form. Check is still the user's.
  void _use(AppState app) {
    final g = _guess;
    if (g.siteId != null && g.siteId != app.tech.siteId) app.changeSite(g.siteId!);
    app.update(() {
      if (app.role == Role.technician) {
        final f = app.tech;
        if (g.taskId != null) f.taskId = g.taskId!;
        if (g.day != null) f.day = app.siteById(f.siteId).clampDay(g.day!);
        if (g.startMinutes != null) f.startMinutes = g.startMinutes!;
      } else {
        final f = app.manager;
        if (g.taskId != null) f.taskId = g.taskId!;
        if (g.day != null) f.fromDay = app.siteById(f.siteId).clampDay(g.day!);
      }
    });
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final g = _guess;
    final start = [
      if (g.day != null) formatRelativeDay(g.day!, app.clock.today),
      if (g.startMinutes != null) formatMinutes(g.startMinutes!),
    ].join(', ');
    final anything = g.siteId != null || g.taskId != null || g.day != null || g.startMinutes != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHeader('Describe it'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: AppSizes.page),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
                child: Text(t('Type your job. We fill in the form for you to check.'), style: AppText.subhead),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  minLines: 2,
                  maxLines: 4,
                  style: AppText.title3,
                  onChanged: (_) => _understand(app),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: 'Blade repair at ${app.rules.sites.values.first.label} tomorrow from 8',
                    hintStyle: AppText.title3.copyWith(color: AppColors.secondary),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (app.ai.available) ...[
                Align(
                  alignment: Alignment.centerRight,
                  child: _thinking
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : TextLink('Understand', onTap: () => _understandWithAi(app)),
                ),
                const SizedBox(height: 8),
                Center(
                  child: GestureDetector(
                    onTap: _thinking ? null : () => _toggleMic(app),
                    child: Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        color: _recording ? AppColors.noGo : AppColors.accent,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(_recording ? Icons.stop : Icons.mic, size: 36, color: Colors.white),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(_recording ? t('Listening… tap to stop') : t('Tap to speak'),
                    textAlign: TextAlign.center, style: AppText.footnote),
              ],
              const SectionHeader('We understood'),
              InsetCard(children: [
                ListRow(title: 'Site', value: g.siteId == null ? '–' : app.siteById(g.siteId!).label),
                ListRow(title: 'Task', value: g.taskId == null ? '–' : app.rules.tasks[g.taskId]!.label),
                ListRow(title: app.role == Role.technician ? 'Start' : 'From', value: start.isEmpty ? '–' : start),
              ]),
              if (anything && (g.siteId == null || g.taskId == null))
                SectionFooter(g.siteId == null ? 'Which site? Pick it in the form.' : 'Which task? Pick it in the form.'),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
          child: Column(children: [
            PillButton('Use these details', onPressed: anything ? () => _use(app) : null),
            const SizedBox(height: 8),
            Text(t('You check the form before anything is decided.'), style: AppText.footnote),
          ]),
        ),
      ],
    );
  }
}
