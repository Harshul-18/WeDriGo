import 'package:flutter/material.dart';

/// A colour and a two-letter code per task, for the schedule and the people
/// overview. Blues and purples only: green, orange and red mean the weather
/// verdict everywhere in the app.
class TaskStyle {
  final Color color;
  final String code;
  const TaskStyle(this.color, this.code);

  static const _byId = {
    'site_access': TaskStyle(Color(0xFF475569), 'SA'),
    'major_corrective_maintenance': TaskStyle(Color(0xFF4338CA), 'MC'),
    'crane_operation': TaskStyle(Color(0xFF0E7490), 'CR'),
    'blade_replacement': TaskStyle(Color(0xFF7E22CE), 'BR'),
    'blade_delamination_repair': TaskStyle(Color(0xFF1D4ED8), 'DR'),
    'tower_inspection': TaskStyle(Color(0xFFA21CAF), 'TI'),
  };

  /// The style of [taskId]; grey with the first two letters for an unknown task.
  static TaskStyle of(String taskId, [String label = '']) =>
      _byId[taskId] ??
      TaskStyle(const Color(0xFF52525B), (label.isEmpty ? taskId : label).substring(0, 2).toUpperCase());
}

/// "Alex Test" -> "AT", "Alex" -> "A".
String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final first = parts.first.characters.first;
  final last = parts.length > 1 ? parts.last.characters.first : '';
  return (first + last).toUpperCase();
}
