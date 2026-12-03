// The Assistant chat's model, with native tool calling (system / user /
// assistant / tool messages), on any OpenAI-compatible API: Groq, or the
// KIT KI-Toolbox. Provider and model can be switched in the AI inspector.
// Also keeps a log of every request and response for the inspector.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'groq_explanation.dart' show groqApiKey;

/// KIT KI-Toolbox key, from `.env` (`KIT_TOOLBOX_API_KEY=...`).
const String kitApiKey = String.fromEnvironment('KIT_TOOLBOX_API_KEY');

/// KIT KI-Toolbox API (OpenAI-compatible). Override with `KIT_API_BASE` in `.env`.
const String kitApiBase = String.fromEnvironment('KIT_API_BASE', defaultValue: 'https://ki-toolbox.scc.kit.edu/api/v1');

/// The default model on Groq.
const String defaultGroqModel = 'openai/gpt-oss-120b';

/// low | medium | high: for gpt-oss on Groq and every KIT model. Thinking tokens count as output.
const String chatReasoningEffort = 'low';

/// Upper limit for one reply, thinking included. Loose on purpose for now.
const int chatMaxCompletionTokens = 8192;

/// The free KIT KI-Toolbox models: the only ones the app may use there.
const List<String> kitFreeModels = ['kit.deepseek-v4-flash', 'kit.glm-5.3-flash'];

/// Model calls in one user turn at most (each tool round is one call).
const int chatMaxSteps = 8;

enum ChatProvider {
  groq('Groq', 'https://api.groq.com/openai/v1', 'GROQ_API_KEY'),
  kit('KIT KI-Toolbox', kitApiBase, 'KIT_TOOLBOX_API_KEY');

  final String label;
  final String baseUrl;

  /// The `.env` name of its key, for messages.
  final String keyName;

  const ChatProvider(this.label, this.baseUrl, this.keyName);

  String get key => switch (this) {
        ChatProvider.groq => groqApiKey,
        ChatProvider.kit => kitApiKey,
      };

  bool get configured => key.isNotEmpty;

  /// The model used when nothing else is chosen.
  String get defaultModel => switch (this) {
        ChatProvider.groq => defaultGroqModel,
        ChatProvider.kit => kitFreeModels.first,
      };

  /// A fixed list of allowed models, or null when any model may be used.
  List<String>? get onlyModels => this == ChatProvider.kit ? kitFreeModels : null;

  /// [model] if this provider allows it, else [defaultModel].
  String allowed(String model) {
    final only = onlyModels;
    return model.isEmpty || (only != null && !only.contains(model)) ? defaultModel : model;
  }
}

/// Which provider and model the chat uses. Saved on the device.
class ChatBackend extends ChangeNotifier {
  ChatProvider provider = ChatProvider.groq;
  String model = defaultGroqModel;

  /// Model ids from the provider's `/models`, after [fetchModels].
  List<String> models = [];
  bool loadingModels = false;
  String? modelsError;

  static const _providerKey = 'chat_provider', _modelKey = 'chat_model';

  ChatBackend() {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    provider = ChatProvider.values.where((p) => p.name == prefs.getString(_providerKey)).firstOrNull ?? provider;
    model = provider.allowed(prefs.getString(_modelKey) ?? '');
    notifyListeners();
  }

  /// True when a key and a model are set.
  bool get ready => provider.configured && model.isNotEmpty;

  /// Known context sizes; null when unknown.
  int? get contextWindow => model.contains('gpt-oss') ? 131072 : null;

  String get label => '${provider.label} · ${model.isEmpty ? 'no model chosen' : model}';

  Future<void> choose(ChatProvider p, String m) async {
    if (p != provider) {
      models = [];
      modelsError = null;
    }
    provider = p;
    model = p.allowed(m.trim());
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_providerKey, p.name);
    await prefs.setString(_modelKey, model);
  }

  /// Loads the model ids the provider offers (OpenAI-compatible `/models`).
  Future<void> fetchModels() async {
    if (provider.onlyModels != null) {
      models = provider.onlyModels!;
      notifyListeners();
      return;
    }
    if (!provider.configured) {
      modelsError = 'No key: put ${provider.keyName}=... in .env and restart the app.';
      notifyListeners();
      return;
    }
    loadingModels = true;
    modelsError = null;
    notifyListeners();
    try {
      final response = await http
          .get(Uri.parse('${provider.baseUrl}/models'), headers: {'Authorization': 'Bearer ${provider.key}'})
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) throw http.ClientException('${response.statusCode}: ${response.body}');
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final list = data is Map ? data['data'] : data;
      models = [
        for (final m in (list as List? ?? const []))
          if (m is Map && m['id'] is String) m['id'] as String else if (m is String) m,
      ]..sort();
    } on Object catch (e) {
      models = [];
      modelsError = 'Could not load models ($e).';
    }
    loadingModels = false;
    notifyListeners();
  }

  /// The request body for one call, as this provider and model expect it.
  Map<String, dynamic> body(List<Map<String, dynamic>> messages, List<Map<String, dynamic>> tools) => {
        'model': model,
        // Thinking goes to a separate field (reasoning / reasoning_content), not
        // into the answer. KIT's models only separate it when this is set.
        if (model.contains('gpt-oss') || provider == ChatProvider.kit) 'reasoning_effort': chatReasoningEffort,
        // Groq knows max_completion_tokens; other OpenAI-compatible APIs max_tokens.
        if (provider == ChatProvider.groq) 'max_completion_tokens': chatMaxCompletionTokens else 'max_tokens': chatMaxCompletionTokens,
        'messages': messages,
        if (tools.isNotEmpty) 'tools': tools,
        if (tools.isNotEmpty) 'tool_choice': 'auto',
      };
}

/// One request to the model and what came back.
class AiExchange {
  final int number;

  /// "step 2" etc.
  final String label;

  /// "Groq", "KIT KI-Toolbox".
  final String provider;
  final DateTime at;
  final Map<String, dynamic> request;

  /// The decoded reply, or null on an error.
  Map<String, dynamic>? response;

  /// HTTP status and body, or the exception, when it failed.
  String? error;
  int? status;
  int ms = 0;

  /// Retries (rate limit, broken tool call) before this answer.
  int retries = 0;

  AiExchange(this.number, this.label, this.provider, this.at, this.request);

  String get model => request['model'] as String? ?? '';

  Map<String, dynamic> get _usage => (response?['usage'] as Map?)?.cast<String, dynamic>() ?? const {};

  int get promptTokens => (_usage['prompt_tokens'] as num?)?.toInt() ?? 0;
  int get completionTokens => (_usage['completion_tokens'] as num?)?.toInt() ?? 0;
  int get totalTokens => (_usage['total_tokens'] as num?)?.toInt() ?? 0;
  int? get reasoningTokens => ((_usage['completion_tokens_details'] as Map?)?['reasoning_tokens'] as num?)?.toInt();
  int? get cachedTokens => ((_usage['prompt_tokens_details'] as Map?)?['cached_tokens'] as num?)?.toInt();

  /// The model's reply message.
  Map<String, dynamic>? get message =>
      ((response?['choices'] as List?)?.firstOrNull as Map?)?['message'] as Map<String, dynamic>?;

  Map<String, dynamic> toJson() => {
        'number': number,
        'label': label,
        'provider': provider,
        'at': at.toIso8601String(),
        'ms': ms,
        'status': status,
        'retries': retries,
        if (error != null) 'error': error,
        'request': request,
        'response': response,
      };
}

/// Every exchange of this app session, newest last.
class AiLog extends ChangeNotifier {
  final List<AiExchange> exchanges = [];

  int _next = 1;

  AiExchange start(String label, String provider, Map<String, dynamic> request) {
    final e = AiExchange(_next++, label, provider, DateTime.now(), request);
    exchanges.add(e);
    notifyListeners();
    return e;
  }

  void done(AiExchange e) {
    debugPrint('AI #${e.number} ${e.label} (${e.provider} ${e.model}): ${e.status} in ${e.ms} ms · '
        'in ${e.promptTokens} / out ${e.completionTokens} tokens${e.error == null ? '' : ' · ${e.error}'}');
    notifyListeners();
  }

  void clear() {
    exchanges.clear();
    notifyListeners();
  }

  AiExchange? get last => exchanges.lastOrNull;

  /// The last call that got an answer (its token counts are known).
  AiExchange? get lastDone => exchanges.where((e) => e.response != null).lastOrNull;
}

/// One model call with tools. Returns the reply message
/// ({"role": "assistant", "content": ..., "tool_calls": [...]}).
Future<Map<String, dynamic>> chatWithTools({
  required ChatBackend backend,
  required List<Map<String, dynamic>> messages,
  required List<Map<String, dynamic>> tools,
  required AiLog log,
  required String label,
}) async {
  final provider = backend.provider;
  if (!provider.configured) throw StateError('No ${provider.label} key: put ${provider.keyName}=... in .env');
  if (backend.model.isEmpty) throw StateError('No model chosen for ${provider.label}: pick one in the AI inspector');
  final body = backend.body(messages, tools);
  final exchange = log.start(label, provider.label, body);
  final watch = Stopwatch()..start();
  Future<http.Response> post() => http
      .post(
        Uri.parse('${provider.baseUrl}/chat/completions'),
        headers: {'Authorization': 'Bearer ${provider.key}', 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      )
      .timeout(const Duration(seconds: 120));
  try {
    var response = await post();
    // Rate limit: wait as the API says (2 to 20 s), up to 3 times.
    // A broken tool call from the model ("tool_use_failed"): try once more.
    var brokenCallRetried = false;
    while (true) {
      if (response.statusCode == 429 && exchange.retries < 3) {
        final wait = double.tryParse(RegExp(r'try again in ([0-9.]+)s').firstMatch(response.body)?[1] ?? '') ?? 8;
        await Future<void>.delayed(Duration(milliseconds: (wait.clamp(2, 20) * 1000).round()));
      } else if (response.statusCode == 400 && response.body.contains('tool_use_failed') && !brokenCallRetried) {
        brokenCallRetried = true;
      } else {
        break;
      }
      exchange.retries++;
      response = await post();
    }
    exchange.status = response.statusCode;
    if (response.statusCode != 200) {
      exchange.error = response.body;
      throw http.ClientException('${provider.label} ${response.statusCode}: ${response.body}');
    }
    exchange.response = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final message = exchange.message;
    if (message == null) throw const FormatException('The API sent no message');
    return message;
  } on Object catch (e) {
    exchange.error ??= '$e';
    rethrow;
  } finally {
    exchange.ms = watch.elapsedMilliseconds;
    log.done(exchange);
  }
}
