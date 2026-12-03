// AI inspector: every request the Assistant chat sent to the model and
// what came back, with token counts and the context size, so it is easy
// to see what happens in the background.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:provider/provider.dart';

import '../../ai/chat_prompts.dart' show prettyJson;
import '../../ai/chat_backend.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';

const _mono = TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Courier New', 'Courier'], fontSize: 12, height: 1.35);

/// Rough token count: about 4 characters per token.
int _estimate(Object? value) => ((value is String ? value : jsonEncode(value)).length / 4).round();

String _n(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

class AiInspectorScreen extends StatelessWidget {
  const AiInspectorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final agent = context.watch<AppState>().assistant;
    return ListenableBuilder(
      listenable: Listenable.merge([agent.log, agent.backend]),
      builder: (context, _) {
        final log = agent.log;
        final backend = agent.backend;
        final window = backend.contextWindow;
        final next = agent.nextRequestMessages();
        final tools = agent.toolSpecs();
        final systemTokens = _estimate(next.first['content']);
        final chatTokens = _estimate(agent.conversation);
        final toolTokens = _estimate(tools);
        final last = log.exchanges.where((e) => e.response != null).lastOrNull;
        final inTotal = log.exchanges.fold(0, (s, e) => s + e.promptTokens);
        final outTotal = log.exchanges.fold(0, (s, e) => s + e.completionTokens);
        return Scaffold(
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 32),
              children: [
                const BackLink('Assistant'),
                LargeTitle('AI inspector',
                    subtitle: 'Up to ${_n(chatMaxCompletionTokens)} tokens out per call · reasoning $chatReasoningEffort (gpt-oss and KIT)'),
                const SectionHeader('Model'),
                _ModelPicker(backend),
                const SectionHeader('Context'),
                _Card(children: [
                  Text(
                    last == null
                        ? 'No request yet.'
                        : 'Last request: ${_n(last.promptTokens)} tokens in'
                            '${window == null ? ' (context size of ${last.model} unknown)' : ' (${(last.promptTokens * 100 / window).toStringAsFixed(1)} % of ${_n(window)})'}',
                    style: AppText.callout,
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: last == null || window == null ? 0 : (last.promptTokens / window).clamp(0, 1),
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Next request, estimated (4 characters ≈ 1 token):\n'
                    '• system message ≈ ${_n(systemTokens)}\n'
                    '• chat so far ≈ ${_n(chatTokens)} (${agent.conversation.length} messages)\n'
                    '• tool definitions ≈ ${_n(toolTokens)} (${tools.length} tools)\n'
                    '• total ≈ ${_n(systemTokens + chatTokens + toolTokens)}',
                    style: AppText.footnote,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'This session: ${log.exchanges.length} calls · ${_n(inTotal)} tokens in · ${_n(outTotal)} tokens out',
                    style: AppText.footnote,
                  ),
                ]),
                Wrap(spacing: 8, children: [
                  TextButton.icon(
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('Next request'),
                    onPressed: () => _showJson(context, 'Next request (${backend.provider.label})', backend.body(next, tools)),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy log'),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: prettyJson([for (final e in log.exchanges) e.toJson()])));
                      showToast(context, 'Copied ${log.exchanges.length} calls as JSON.');
                    },
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Clear log'),
                    onPressed: log.exchanges.isEmpty ? null : log.clear,
                  ),
                ]),
                SectionHeader('Calls (${log.exchanges.length}, newest first)'),
                if (log.exchanges.isEmpty)
                  const Text('Send a message in the Assistant tab; every model call shows here.', style: AppText.footnote),
                for (final e in log.exchanges.reversed) _ExchangeTile(e),
              ],
            ),
          ),
        );
      },
    );
  }
}

void _showJson(BuildContext context, String title, Object? value) {
  final text = prettyJson(value);
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(Icons.copy),
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
          ),
        ],
      ),
      body: SingleChildScrollView(padding: const EdgeInsets.all(12), child: SelectableText(text, style: _mono)),
    ),
  ));
}

class _Card extends StatelessWidget {
  final List<Widget> children;

  const _Card({required this.children});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );
}

/// One model call: what was sent, what came back.
class _ExchangeTile extends StatelessWidget {
  final AiExchange e;

  const _ExchangeTile(this.e);

  @override
  Widget build(BuildContext context) {
    final sent = (e.request['messages'] as List).cast<Map<String, dynamic>>();
    final reply = e.message;
    final ok = e.response != null;
    final running = !ok && e.error == null;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(16)),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          shape: const Border(),
          title: Text(
            '#${e.number} · ${e.label} · ${e.model} · ${running ? 'running…' : '${e.status ?? 'error'} · ${_n(e.ms)} ms'}',
            style: AppText.headline.copyWith(color: ok || running ? AppColors.text : AppColors.noGo),
          ),
          subtitle: Text(
            ok
                ? 'in ${_n(e.promptTokens)}${e.cachedTokens == null || e.cachedTokens == 0 ? '' : ' (${_n(e.cachedTokens!)} cached)'}'
                    ' · out ${_n(e.completionTokens)}${e.reasoningTokens == null ? '' : ' (reasoning ${_n(e.reasoningTokens!)})'}'
                    ' · ${sent.length} messages sent'
                    '${e.retries == 0 ? '' : ' · ${e.retries} retries'}'
                    '${reply == null ? '' : ' → ${_replySummary(reply)}'}'
                : running
                    ? '${sent.length} messages sent'
                    : (e.error ?? ''),
            style: AppText.footnote,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('SENT (${sent.length} messages, ${(e.request['tools'] as List?)?.length ?? 0} tools)', style: AppText.caption),
            const SizedBox(height: 4),
            for (final m in sent) _MessageBlock(m),
            const SizedBox(height: 8),
            const Text('RECEIVED', style: AppText.caption),
            const SizedBox(height: 4),
            if (reply != null) _MessageBlock(reply, received: true),
            if (e.error != null) SelectableText(e.error!, style: _mono.copyWith(color: AppColors.noGo)),
            Wrap(spacing: 8, children: [
              TextButton(onPressed: () => _showJson(context, 'Call #${e.number}: request', e.request), child: const Text('Raw request')),
              TextButton(onPressed: () => _showJson(context, 'Call #${e.number}: response', e.response ?? e.error), child: const Text('Raw response')),
            ]),
          ],
        ),
      ),
    );
  }

  static String _replySummary(Map<String, dynamic> m) {
    final calls = (m['tool_calls'] as List?) ?? const [];
    if (calls.isNotEmpty) return 'tools: ${[for (final c in calls) (c['function'] as Map)['name']].join(', ')}';
    return 'text answer';
  }
}

/// One message with its role tag. The system message starts folded.
class _MessageBlock extends StatelessWidget {
  final Map<String, dynamic> m;
  final bool received;

  const _MessageBlock(this.m, {this.received = false});

  static const _colors = {
    'system': AppColors.grey,
    'user': AppColors.accent,
    'assistant': AppColors.go,
    'tool': AppColors.delay,
  };

  @override
  Widget build(BuildContext context) {
    final role = m['role'] as String? ?? '?';
    final color = _colors[role] ?? AppColors.grey;
    final parts = <Widget>[];
    final reasoning = m['reasoning'] ?? m['reasoning_content'];
    if (received && reasoning is String && reasoning.trim().isNotEmpty) {
      parts.add(Text('reasoning', style: AppText.caption.copyWith(fontStyle: FontStyle.italic)));
      parts.add(SelectableText(reasoning.trim(), style: _mono.copyWith(color: AppColors.secondary)));
      parts.add(const SizedBox(height: 6));
    }
    final content = m['content'];
    if (content is String && content.isNotEmpty) {
      parts.add(SelectableText(role == 'tool' ? _maybePretty(content) : content, style: _mono));
    }
    for (final c in (m['tool_calls'] as List?) ?? const []) {
      final f = (c as Map)['function'] as Map;
      parts.add(SelectableText('→ ${f['name']}(${f['arguments']})   [${c['id']}]', style: _mono.copyWith(fontWeight: FontWeight.w600)));
    }
    final tag = '${role.toUpperCase()}${role == 'tool' ? ' · ${m['tool_call_id']}' : ''}'
        ' · ≈${_n(_estimate(m))} tokens';
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: parts);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: color, width: 3)),
        color: AppColors.background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: role == 'system'
          ? Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                dense: true,
                shape: const Border(),
                title: Text(tag, style: AppText.caption.copyWith(color: color, fontWeight: FontWeight.w600)),
                childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                children: [body],
              ),
            )
          : Padding(
              padding: const EdgeInsets.all(8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tag, style: AppText.caption.copyWith(color: color, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                body,
              ]),
            ),
    );
  }

  static String _maybePretty(String s) {
    try {
      return prettyJson(jsonDecode(s));
    } on FormatException {
      return s;
    }
  }
}


/// Provider chips, the model in use, and a list of the provider's models.
class _ModelPicker extends StatelessWidget {
  final ChatBackend backend;

  const _ModelPicker(this.backend);

  @override
  Widget build(BuildContext context) {
    final b = backend;
    return _Card(children: [
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final p in ChatProvider.values)
          ChoiceChip(
            label: Text(p.configured ? p.label : '${p.label} (no key)'),
            selected: b.provider == p,
            onSelected: (_) => b.choose(p, p.defaultModel),
          ),
      ]),
      const SizedBox(height: 8),
      Text('Model: ${b.model.isEmpty ? 'none chosen yet' : b.model}', style: AppText.callout),
      Text(
        b.provider.configured
            ? b.provider.baseUrl
            : 'No key: add ${b.provider.keyName}=... to .env, then restart the app.',
        style: AppText.footnote,
      ),
      if (b.provider.onlyModels case final only?) ...[
        const SizedBox(height: 4),
        Text('Only the free KIT models are used:', style: AppText.footnote),
        const SizedBox(height: 4),
        Wrap(spacing: 6, children: [
          for (final m in only)
            ChoiceChip(label: Text(m), selected: m == b.model, onSelected: (_) => b.choose(b.provider, m)),
        ]),
      ] else
      Wrap(spacing: 8, children: [
        TextButton.icon(
          icon: b.loadingModels
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.list, size: 18),
          label: Text(b.models.isEmpty ? 'Load models' : 'Reload models'),
          onPressed: b.loadingModels ? null : b.fetchModels,
        ),
        TextButton.icon(
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('Type a model id'),
          onPressed: () => _typeModel(context),
        ),
      ]),
      if (b.modelsError != null) Text(b.modelsError!, style: AppText.footnote.copyWith(color: AppColors.noGo)),
      if (b.models.isNotEmpty && b.provider.onlyModels == null) ...[
        Text('${b.models.length} models. Tap one to use it:', style: AppText.footnote),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final m in b.models)
            ChoiceChip(
              label: Text(m, style: const TextStyle(fontSize: 12)),
              selected: m == b.model,
              onSelected: (_) => b.choose(b.provider, m),
            ),
        ]),
      ],
    ]);
  }

  Future<void> _typeModel(BuildContext context) async {
    final field = TextEditingController(text: backend.model);
    final id = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Model id on ${backend.provider.label}'),
        content: TextField(controller: field, autofocus: true, decoration: const InputDecoration(hintText: 'for example openai/gpt-oss-120b')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(context).pop(field.text), child: const Text('Use')),
        ],
      ),
    );
    if (id != null && id.trim().isNotEmpty) await backend.choose(backend.provider, id);
  }
}
