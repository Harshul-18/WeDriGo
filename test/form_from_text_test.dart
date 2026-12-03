import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:wedrigo/ai/form_from_text.dart';
import 'package:wedrigo/core/rules.dart';

void main() {
  final rules = buildRuleSet(
    thresholdsCsv: File('assets/thresholds.csv').readAsStringSync(),
    sitesCsv: File('assets/sites.csv').readAsStringSync(),
    settingsCsv: File('assets/task_settings.csv').readAsStringSync(),
  );

  test('prompt lists every site and task, a calendar and examples', () {
    final prompt = formSystemPrompt(rules, DateTime.utc(2025, 1, 1));
    for (final id in [...rules.sites.keys, ...rules.tasks.keys]) {
      expect(prompt, contains(id));
    }
    expect(prompt, contains('2025-01-02 Thursday (tomorrow)'));
    expect('Input:'.allMatches(prompt).length, 3);
  });

  test('a full reply fills the form, and the task sets the role', () {
    final d = parseFormReply(
      'Here you go:\n```json\n{"role":"technician","site":"suderdeich","task":"crane_operation",'
      '"date":"2025-01-02","start":"7:30","end":"16:00","period_hours":72,'
      '"climb_down_minutes":15,"unclear":[]}\n```',
      rules,
    );
    expect(d.role, Role.manager); // crane_operation is a manager task
    expect(d.siteId, 'suderdeich');
    expect(d.taskId, 'crane_operation');
    expect(d.date, DateTime.utc(2025, 1, 2));
    expect(d.start, const TimeOfDay(hour: 7, minute: 30));
    expect(d.end, const TimeOfDay(hour: 16, minute: 0));
    expect(d.periodHours, 72);
    expect(d.climbDownMinutes, 20); // rounded up, never down
    expect(d.notes.single, contains('rounded up'));
  });

  test('unknown or impossible values are dropped with a note', () {
    final d = parseFormReply(
      '{"role":null,"site":"turbine_7","task":"painting","date":"2031-05-05",'
      '"start":"25:00","end":null,"period_hours":12,"climb_down_minutes":45,'
      '"unclear":["no task given"]}',
      rules,
    );
    expect(d.siteId, isNull);
    expect(d.taskId, isNull);
    expect(d.start, isNull);
    expect(d.periodHours, isNull);
    expect(d.climbDownMinutes, 30);
    expect(
      d.notes.join(' '),
      allOf(
        contains('no task given'),
        contains('turbine_7'),
        contains('painting'),
        contains('start time'),
        contains('45 min'),
      ),
    );
  });

  test('a date outside the site data is left out', () {
    final d = parseFormReply('{"site":"suderdeich","date":"2031-05-05"}', rules);
    expect(d.date, isNull);
    expect(d.notes.single, contains('outside the forecast data'));
  });

  test('a reply with no JSON is an error', () {
    expect(() => parseFormReply('Sorry, I cannot help.', rules), throwsFormatException);
  });

  test('formFromText sends the few-shot prompt and parses the answer', () async {
    late Map<String, dynamic> sent;
    final client = MockClient((request) async {
      sent = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content':
                    '{"role":"technician","site":"suderdeich",'
                    '"task":"blade_delamination_repair","date":"2025-01-02","start":"07:30",'
                    '"end":null,"period_hours":null,"climb_down_minutes":10,"unclear":[]}',
              },
            },
          ],
        }),
        200,
      );
    });
    final d = await formFromText(
      'Blattreparatur in Suderdeich morgen ab 7:30, 10 Minuten zum Abstieg',
      rules: rules,
      today: DateTime.utc(2025, 1, 1),
      client: client,
      apiKey: 'test',
      proxyUrl: '',
    );
    final messages = sent['messages'] as List;
    expect(messages.first['content'], contains('Examples:'));
    expect(messages.last['content'], contains('Blattreparatur'));
    expect(sent['max_tokens'], 500);
    expect(d.taskId, 'blade_delamination_repair');
    expect(d.start, const TimeOfDay(hour: 7, minute: 30));
    expect(d.climbDownMinutes, 10);
    expect(d.notes, isEmpty);
  });
}
