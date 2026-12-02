import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/server_config.dart' show serverHeaders, serverUrl;

const String _groqEndpoint = 'https://api.groq.com/openai/v1/chat/completions';

const String groqModel = 'openai/gpt-oss-20b';

/// Groq API key, passed at launch with `--dart-define=GROQ_API_KEY=...`.
///
/// For local demos only: a key compiled into the app can be read from it.
const String groqApiKey = String.fromEnvironment('GROQ_API_KEY');

const String _explicitProxyUrl = String.fromEnvironment('AI_PROXY_URL');

/// URL of the server route that holds the key: `AI_PROXY_URL` if given,
/// otherwise `WEDRIGO_SERVER` + `/ai`. See `deploy/worker.js`.
///
/// When set, the app sends no key and uses the server instead of Groq.
const String aiProxyUrl = _explicitProxyUrl != ''
    ? _explicitProxyUrl
    : (serverUrl == '' ? '' : '$serverUrl/ai');

bool get groqConfigured => groqApiKey.isNotEmpty;

bool get proxyConfigured => aiProxyUrl.isNotEmpty;

/// True when the app can reach a language model, by proxy or key.
bool get aiConfigured => proxyConfigured || groqConfigured;

/// Where the model is reached, for the label on AI text.
String get aiRoute => proxyConfigured ? 'via proxy' : 'Groq';

/// Sends one system and one user message and returns the reply text.
///
/// Uses [aiProxyUrl] when set, otherwise Groq directly with [groqApiKey].
Future<String> groqChat({
  required String system,
  required String user,
  http.Client? client,
  String? apiKey,
  String? proxyUrl,
  Duration timeout = const Duration(seconds: 6),
  int maxTokens = 220,
}) async {
  final proxy = proxyUrl ?? aiProxyUrl;
  final key = apiKey ?? groqApiKey;
  if (proxy.isEmpty && key.isEmpty) {
    throw StateError(
      'No AI route. Run with --dart-define=AI_PROXY_URL=... '
      'or --dart-define=GROQ_API_KEY=...',
    );
  }

  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(
          Uri.parse(proxy.isNotEmpty ? proxy : _groqEndpoint),
          headers: {
            if (proxy.isEmpty) 'Authorization': 'Bearer $key',
            if (proxy.isNotEmpty) ...serverHeaders,
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'model': groqModel,
            'temperature': 0.2,
            'max_tokens': maxTokens,
            'messages': [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': user},
            ],
          }),
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw http.ClientException('AI ${response.statusCode}: ${response.body}');
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final choices = data['choices'] as List<dynamic>;
    final message = choices.first['message'] as Map<String, dynamic>;
    return message['content'] as String;
  } finally {
    if (client == null) httpClient.close();
  }
}
