import 'dart:convert';

import 'package:http/http.dart' as http;

const String _groqEndpoint = 'https://api.groq.com/openai/v1/chat/completions';

const String _groqModel = 'llama-3.3-70b-versatile';

const String _systemPrompt =
    'You rewrite a wind-farm safety decision in one short sentence for a technician. '
    'Keep the same Go, Delay, or No-Go decision. Do not change the times or the hazards.';

/// Groq API key, passed at launch with `--dart-define=GROQ_API_KEY=...`.
const String groqApiKey = String.fromEnvironment('GROQ_API_KEY');

/// Sends [reason] to Groq and returns the model's reply text.
///
/// [reason] is the decision sentence already produced by the safety engine.
Future<String> explainWithGroq(
  String reason, {
  http.Client? client,
  String? apiKey,
}) async {
  final key = apiKey ?? groqApiKey;
  if (key.isEmpty) {
    throw StateError(
      'GROQ_API_KEY is empty. Run with --dart-define=GROQ_API_KEY=your_key',
    );
  }

  final httpClient = client ?? http.Client();
  final closeClient = client == null;
  try {
    final response = await httpClient.post(
      Uri.parse(_groqEndpoint),
      headers: {
        'Authorization': 'Bearer $key',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'model': _groqModel,
        'messages': [
          {'role': 'system', 'content': _systemPrompt},
          {'role': 'user', 'content': reason},
        ],
      }),
    );
    if (response.statusCode != 200) {
      throw Exception('Groq ${response.statusCode}: ${response.body}');
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = data['choices'] as List<dynamic>;
    final message = choices.first['message'] as Map<String, dynamic>;
    return message['content'] as String;
  } finally {
    if (closeClient) httpClient.close();
  }
}
