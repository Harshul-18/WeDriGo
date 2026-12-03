import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:wedrigo/ai/reason_endpoint.dart';
import 'package:wedrigo/core/engine.dart';
import 'package:wedrigo/core/explain.dart';
import 'package:wedrigo/core/rules.dart';
import 'package:wedrigo/core/weather.dart';

const site = Site(id: 'test', label: 'Test', lat: 0, lon: 0);
const task = TaskRule(
  id: 'repair',
  label: 'Repair',
  role: Role.technician,
  window: Duration(hours: 1),
  limits: [LimitRule(variable: 'wg_10m', op: Comparison.lt, threshold: 12, unit: 'm/s')],
);
final day = DateTime.utc(2026, 2, 3);

Assessment noGo() {
  final rows = [
    for (var i = 0; i < 12; i++)
      WeatherRow(time: day.add(Duration(hours: 8, minutes: 10 * i)), values: const {'wg_10m': 20}),
  ];
  return assessTask(
    rows: rows,
    task: task,
    site: site,
    plannedStart: day.add(const Duration(hours: 8)),
    required: task.window!,
    periodEnd: rows.last.time.add(forecastStep),
  );
}

HttpReasonEndpoint endpoint(http.Response Function(http.Request) reply) =>
    HttpReasonEndpoint(Uri.parse('https://example.test/reason'), client: MockClient((r) async => reply(r)));

void main() {
  final a = noGo();

  test('local reason is generated from the check', () async {
    final r = await const LocalReasonEndpoint().reasonFor(a);
    expect(r.source, ReasonSource.rules);
    expect(r.text, templateExplanation(a));
  });

  test('endpoint gets the facts and its reason is used', () async {
    late Map<String, dynamic> sent;
    final r = await endpoint((req) {
      sent = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response('{"reason":"No-Go: gusts stay above the limit all morning."}', 200);
    }).reasonFor(a);
    expect((sent['facts'] as Map)['decision'], a.decision.label);
    expect(r.source, ReasonSource.endpoint);
    expect(r.text, startsWith('No-Go'));
  });

  test('a reply that changes the decision is ignored', () async {
    final r = await endpoint((_) => http.Response('{"reason":"Go ahead, it is fine."}', 200)).reasonFor(a);
    expect(r.source, ReasonSource.rules);
  });

  test('a failing endpoint falls back to the local reason', () async {
    final r = await endpoint((_) => http.Response('oops', 500)).reasonFor(a);
    expect(r.source, ReasonSource.rules);
    expect(r.text, templateExplanation(a));
  });
}
