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

/// Groq model for prompts with a photo (the text model cannot see images).
const String groqVisionModel = String.fromEnvironment(
  'GROQ_VISION_MODEL',
  defaultValue: 'qwen/qwen3.8-27b', // Groq's vision model for this key (Dec 2026)
);

/// One JSON answer from Groq, for testing the assistant's thinking step on
/// the cloud. Returns (reply text, input tokens, output tokens); the token
/// counts are Groq's own, so the cost card shows real numbers.
Future<(String, int, int)> groqJson(String prompt, {List<int>? image, int maxTokens = 350}) async {
  if (groqApiKey.isEmpty) throw StateError('Pass --dart-define=GROQ_API_KEY=...');
  final content = image == null
      ? prompt
      : [
          {'type': 'text', 'text': prompt},
          {
            'type': 'image_url',
            'image_url': {'url': 'data:image/jpeg;base64,${base64Encode(image)}'},
          },
        ];
  Future<http.Response> post() => http
      .post(
        Uri.parse(_groqEndpoint),
        headers: {'Authorization': 'Bearer $groqApiKey', 'Content-Type': 'application/json'},
        body: jsonEncode({
          'model': image == null ? groqModel : groqVisionModel,
          'temperature': 0,
          // Both models think before they answer; that counts as output too.
          'max_completion_tokens': maxTokens + (image == null ? 700 : 1500),
          if (image == null) 'reasoning_effort': 'low',
          'response_format': {'type': 'json_object'},
          'messages': [
            {'role': 'user', 'content': content},
          ],
        }),
      )
      // Short, so a weak connection switches to the offline model quickly.
      .timeout(const Duration(seconds: 15));
  var response = await post();
  // Free Groq keys allow about 8,000 tokens a minute: wait as Groq says
  // (at least 2 s), then try again, up to 3 more times.
  for (var tries = 0; response.statusCode == 429 && tries < 3; tries++) {
    final wait = double.tryParse(RegExp(r'try again in ([0-9.]+)s').firstMatch(response.body)?[1] ?? '') ?? 8;
    await Future<void>.delayed(Duration(milliseconds: (wait.clamp(2, 15) * 1000).round()));
    response = await post();
  }
  if (response.statusCode != 200) {
    throw http.ClientException('Groq ${response.statusCode}: ${response.body}');
  }
  final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  final text = (data['choices'] as List).first['message']['content'] as String? ?? '';
  final usage = data['usage'] as Map<String, dynamic>? ?? {};
  return (text, (usage['prompt_tokens'] as num?)?.toInt() ?? 0, (usage['completion_tokens'] as num?)?.toInt() ?? 0);
}

/// Speech to text on Groq (Whisper), used when the phone is online.
/// [wav] is a WAV file. Returns the text, or '' when nothing was said.
Future<String> groqTranscribe(List<int> wav, {String language = 'en'}) async {
  if (groqApiKey.isEmpty) throw StateError('Pass --dart-define=GROQ_API_KEY=...');
  final request = http.MultipartRequest('POST', Uri.parse('https://api.groq.com/openai/v1/audio/transcriptions'))
    ..headers['Authorization'] = 'Bearer $groqApiKey'
    ..fields['model'] = 'whisper-large-v3-turbo'
    ..fields['language'] = language
    ..fields['response_format'] = 'json'
    // Spelling hints, so "Leiferde" is not heard as "Leiford".
    ..fields['prompt'] = 'Wind turbine sites: Suderdeich, Schonwohld, Natenstedt, Leiferde. Crane lift, blade repair, tower inspection.'
    ..files.add(http.MultipartFile.fromBytes('file', wav, filename: 'speech.wav'));
  final response = await http.Response.fromStream(await request.send().timeout(const Duration(seconds: 15)));
  if (response.statusCode != 200) {
    throw http.ClientException('Groq ${response.statusCode}: ${response.body}');
  }
  final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  return (data['text'] as String? ?? '').trim();
}

/// Sends one system and one user message and returns the reply text.
///
/// Uses [aiProxyUrl] when set, otherwise Groq directly with [groqApiKey].
Future<String> groqChat({
  required String system,
  required String user,
  http.Client? client,
  String? apiKey,
  String? proxyUrl,
  Duration timeout = const Duration(seconds: 10),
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
            // The model thinks before it answers, and that counts too.
            'max_tokens': maxTokens + 500,
            'reasoning_effort': 'low',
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
