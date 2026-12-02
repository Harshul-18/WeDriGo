import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/interfaces.dart';
import '../../core/format.dart';
import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';

/// The form filler in use. Rule-based for now; an AI version can replace it.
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
  FormGuess _guess = const FormGuess();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _understand(AppState app) {
    setState(() {
      _guess = formFiller.fill(_text.text, rules: app.rules, today: app.clock.today, role: app.role);
    });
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
        if (g.startMinutes != null) f.workStartMinutes = g.startMinutes!;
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
              const Padding(
                padding: EdgeInsets.fromLTRB(0, 4, 0, 12),
                child: Text('Type your job. We fill in the form for you to check.', style: AppText.subhead),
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
              const SizedBox(height: 20),
              Center(
                child: Container(
                  width: 84,
                  height: 84,
                  decoration: const BoxDecoration(color: AppColors.fill, shape: BoxShape.circle),
                  child: const Icon(Icons.mic_none, size: 36, color: AppColors.grey),
                ),
              ),
              const SizedBox(height: 8),
              const Text('Voice coming soon', textAlign: TextAlign.center, style: AppText.footnote),
              const SectionHeader('We understood'),
              InsetCard(children: [
                ListRow(title: 'Site', value: g.siteId == null ? '–' : app.siteById(g.siteId!).label),
                ListRow(title: 'Task', value: g.taskId == null ? '–' : app.rules.tasks[g.taskId]!.label),
                ListRow(title: app.role == Role.technician ? 'Start' : 'From', value: start.isEmpty ? '–' : start),
              ]),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 8),
          child: Column(children: [
            PillButton('Use these details', onPressed: anything ? () => _use(app) : null),
            const SizedBox(height: 8),
            const Text('You check the form before anything is decided.', style: AppText.footnote),
          ]),
        ),
      ],
    );
  }
}
