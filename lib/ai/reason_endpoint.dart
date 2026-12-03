// The "Why" text on the technician screen, behind one endpoint.
//
// Today the text is generated on the phone from the check (works offline).
// Later a server or AI service can write it instead: run the app with
// `--dart-define=WEDRIGO_REASON_URL=https://…` and the app POSTs the check's
// facts there. Whatever the server answers, the decision stays the engine's.
//
// Request  (POST, JSON): {"facts": { …assessmentFacts… }}
// Response (200, JSON):  {"reason": "One or two plain sentences."}
//
// The reply must name the same decision as `facts.decision` (Go, Delay or
// No-Go) and only use times and days found in the facts; otherwise the app
// ignores it and shows the local text.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/engine.dart';
import '../core/explain.dart';
import 'assistant.dart' show keepsDecision, isGrounded;

/// Where the reason text comes from, so the screen can label it.
enum ReasonSource { rules, endpoint }

class Reason {
  final String text;
  final ReasonSource source;
  const Reason(this.text, this.source);
}

/// Writes why a task can or cannot be done, from a finished check.
abstract class ReasonEndpoint {
  Future<Reason> reasonFor(Assessment a);
}

/// Generated on the phone from the check alone. No network.
class LocalReasonEndpoint implements ReasonEndpoint {
  const LocalReasonEndpoint();

  @override
  Future<Reason> reasonFor(Assessment a) async => Reason(templateExplanation(a), ReasonSource.rules);
}

/// Asks a remote endpoint. Falls back to [fallback] when the call fails, the
/// reply is empty, or the reply changes the decision or invents times.
class HttpReasonEndpoint implements ReasonEndpoint {
  final Uri url;
  final ReasonEndpoint fallback;
  final http.Client? client;

  const HttpReasonEndpoint(this.url, {this.fallback = const LocalReasonEndpoint(), this.client});

  @override
  Future<Reason> reasonFor(Assessment a) async {
    final facts = jsonEncode({'facts': assessmentFacts(a)});
    final c = client ?? http.Client();
    try {
      final response = await c
          .post(url, headers: {'Content-Type': 'application/json'}, body: facts)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final text = (jsonDecode(response.body) as Map<String, dynamic>)['reason'];
        if (text is String && text.trim().isNotEmpty) {
          final reply = text.trim();
          if (keepsDecision(reply, a.decision) && isGrounded(reply, facts)) {
            return Reason(reply, ReasonSource.endpoint);
          }
        }
      }
    } catch (_) {
      // Offline or a bad reply: use the local text below.
    } finally {
      if (client == null) c.close();
    }
    return fallback.reasonFor(a);
  }
}

/// Set with `--dart-define=WEDRIGO_REASON_URL=…`. Empty: local text only.
const String reasonUrl = String.fromEnvironment('WEDRIGO_REASON_URL');

/// The endpoint the app uses.
final ReasonEndpoint reasonEndpoint =
    reasonUrl.isEmpty ? const LocalReasonEndpoint() : HttpReasonEndpoint(Uri.parse(reasonUrl));
