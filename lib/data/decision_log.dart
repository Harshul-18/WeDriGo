import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/engine.dart';
import '../core/explain.dart';
import '../core/format.dart';
import '../core/weather.dart';

/// One check, with the forecast and rule file that produced it.
class LogEntry {
  final DateTime checkedAt;
  final String role;
  final String task;
  final String site;
  final DateTime plannedStart;
  final String decision;
  final bool caution;
  final String? workSlot;
  final String reason;
  final DateTime forecastFetchedAt;
  final bool fromCache;
  final String rulesFingerprint;

  /// Verdict from the organisers' thresholds alone, when it differs.
  final String? organiserDecision;

  const LogEntry({
    required this.checkedAt,
    required this.role,
    required this.task,
    required this.site,
    required this.plannedStart,
    required this.decision,
    required this.caution,
    required this.workSlot,
    required this.reason,
    required this.forecastFetchedAt,
    required this.fromCache,
    required this.rulesFingerprint,
    this.organiserDecision,
  });

  factory LogEntry.fromAssessment(
    Assessment a,
    ForecastSnapshot snapshot,
    String rulesFingerprint,
  ) {
    final slot = a.workSlot;
    return LogEntry(
      checkedAt: DateTime.now().toUtc(),
      role: a.task.role.label,
      task: a.task.label,
      site: a.site.label,
      plannedStart: a.plannedStart,
      decision: a.decision.label,
      caution: a.caution,
      workSlot: slot == null ? null : formatSlot(slot.start, slot.end),
      reason: whyText(a),
      forecastFetchedAt: snapshot.fetchedAt,
      fromCache: snapshot.fromCache,
      rulesFingerprint: rulesFingerprint,
      organiserDecision: a.tightened ? a.organiserDecision!.label : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'checkedAt': checkedAt.toIso8601String(),
        'role': role,
        'task': task,
        'site': site,
        'plannedStart': plannedStart.toIso8601String(),
        'decision': decision,
        'caution': caution,
        'workSlot': workSlot,
        'reason': reason,
        'forecastFetchedAt': forecastFetchedAt.toIso8601String(),
        'fromCache': fromCache,
        'rulesFingerprint': rulesFingerprint,
        'organiserDecision': organiserDecision,
      };

  factory LogEntry.fromJson(Map<String, dynamic> json) => LogEntry(
        checkedAt: DateTime.parse(json['checkedAt'] as String).toUtc(),
        role: json['role'] as String,
        task: json['task'] as String,
        site: json['site'] as String,
        plannedStart: DateTime.parse(json['plannedStart'] as String).toUtc(),
        decision: json['decision'] as String,
        caution: json['caution'] as bool,
        workSlot: json['workSlot'] as String?,
        reason: json['reason'] as String,
        forecastFetchedAt: DateTime.parse(json['forecastFetchedAt'] as String).toUtc(),
        fromCache: json['fromCache'] as bool,
        rulesFingerprint: json['rulesFingerprint'] as String,
        organiserDecision: json['organiserDecision'] as String?,
      );
}

/// Checks made on this phone, newest first.
class DecisionLog extends ChangeNotifier {
  static const _key = 'decision_log';
  static const _maxEntries = 200;

  List<LogEntry> _entries = [];

  List<LogEntry> get entries => List.unmodifiable(_entries);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final loaded = <LogEntry>[];
    for (final item in prefs.getStringList(_key) ?? const <String>[]) {
      try {
        loaded.add(LogEntry.fromJson(jsonDecode(item) as Map<String, dynamic>));
      } on Object {
        // Skip entries written by an older app version.
      }
    }
    _entries = loaded;
    notifyListeners();
  }

  Future<void> add(LogEntry entry) async {
    _entries = [entry, ..._entries].take(_maxEntries).toList();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [for (final e in _entries) jsonEncode(e.toJson())]);
  }

  Future<void> clear() async {
    _entries = [];
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  String toCsv() {
    String cell(Object? value) => '"${(value ?? '').toString().replaceAll('"', '""')}"';
    final header = [
      'checked_at_utc', 'role', 'task', 'site', 'planned_start_utc', 'decision',
      'caution', 'work_slot', 'reason', 'forecast_fetched_at_utc', 'offline_copy',
      'rules_fingerprint', 'organiser_rule_decision',
    ].join(',');
    final rows = [
      for (final e in _entries)
        [
          e.checkedAt.toIso8601String(), e.role, e.task, e.site,
          e.plannedStart.toIso8601String(), e.decision, e.caution, e.workSlot,
          e.reason, e.forecastFetchedAt.toIso8601String(), e.fromCache,
          e.rulesFingerprint, e.organiserDecision,
        ].map(cell).join(','),
    ];
    return [header, ...rows].join('\n');
  }
}
