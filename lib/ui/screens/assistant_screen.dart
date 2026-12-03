import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/on_device_ai.dart';
import '../../ai/usage.dart';
import '../../core/config.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';

/// One word for the assistant's state, as shown in Settings.
String aiStatusText(OnDeviceAi ai) => switch (ai.status) {
      AiStatus.checking => 'Checking…',
      AiStatus.unsupported => 'Not supported on this phone',
      AiStatus.notDownloaded => 'Not downloaded',
      AiStatus.downloading => 'Downloading ${ai.progress}%',
      AiStatus.ready => ai.enabled ? 'Ready' : 'Switched off',
    };

/// Settings → Offline assistant: download, status and delete.
class AssistantScreen extends StatelessWidget {
  const AssistantScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ai = context.watch<AppState>().ai;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 24),
          children: [
            const BackLink('Settings'),
            const LargeTitle('Offline assistant',
                subtitle: 'Understands what you say or type, on this phone only. It never decides Go, Delay or No-Go.'),
            InsetCard(children: [
              ListRow(title: 'Status', value: aiStatusText(ai)),
              ListRow(title: 'Size', value: OnDeviceAi.sizeText),
              ListRow(title: 'AI outputs', value: '${ai.outputs}, rejected: ${ai.rejected}'),
            ]),
            if (ai.status == AiStatus.downloading)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: LinearProgressIndicator(value: ai.progress / 100),
              ),
            if (ai.note != null) SectionFooter(ai.note!),
            const SizedBox(height: 16),
            if (ai.status == AiStatus.notDownloaded)
              PillButton('Download (${OnDeviceAi.sizeText})', onPressed: ai.download),
            if (ai.status == AiStatus.ready)
              PillButton('Delete model', style: PillStyle.plain, color: AppColors.noGo, onPressed: ai.delete),
            const SectionFooter(
              'Download on Wi-Fi. Without the assistant everything still works: '
              'typing, buttons and the volume-up press.',
            ),
            const SizedBox(height: 16),
            _UsageCard(ai.calls),
          ],
        ),
      ),
    );
  }
}

/// Tokens used so far, and what the same calls would cost on a cloud API.
class _UsageCard extends StatelessWidget {
  final List<AiCall> calls;
  const _UsageCard(this.calls);

  String _usd(double v) => '\$${v < 0.01 ? v.toStringAsFixed(4) : v.toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    if (calls.isEmpty) {
      return const SectionFooter('Token use: no AI calls yet in this session.');
    }
    final rows = usageByKind(calls);
    final total = rows.last;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionFooter('TOKEN USE · IF THIS RAN ON AN API'),
      InsetCard(children: [
        for (final r in rows)
          ListRow(title: '${r.kind} · ${r.calls}×', value: '${r.inTokens} in · ${r.outTokens} out'),
      ]),
      const SizedBox(height: 8),
      InsetCard(children: [
        for (final model in apiPrices.keys) ListRow(title: model, value: _usd(total.cost(model))),
      ]),
      SectionFooter(
        'Average per call: ${total.perCallIn} tokens in, ${total.perCallOut} out. '
        'A photo counts as $apiTokensPerPhoto tokens. Counted with Gemma\'s tokenizer, '
        'so expect about ±25% on Claude. Speech-to-text '
        '(${total.audioMinutes.toStringAsFixed(1)} min) would be billed per minute.',
      ),
    ]);
  }
}
