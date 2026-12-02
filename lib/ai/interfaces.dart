// Hooks for later AI and voice features.
//
// Each interface has a simple rule-based version that the app uses now. An AI
// version (for example the Groq code in this folder, or an on-device model)
// can replace it later without changing the screens.

import 'dart:async';

import 'package:flutter/services.dart';

import '../core/engine.dart';
import '../core/explain.dart';
import '../core/rules.dart';

/// Writes the "Why" text on a result screen.
abstract class ExplanationProvider {
  String explain(Assessment a);
}

/// The rule-based text, built only from the check. Works offline.
class RuleExplanation implements ExplanationProvider {
  const RuleExplanation();

  @override
  String explain(Assessment a) => whyText(a);
}

/// What a sentence like "Blade repair at Hardegsen tomorrow from 8" says.
/// Null fields were not understood.
class FormGuess {
  final String? siteId;
  final String? taskId;
  final DateTime? day;
  final int? startMinutes;

  const FormGuess({this.siteId, this.taskId, this.day, this.startMinutes});
}

/// Turns a sentence into Plan form fields.
abstract class FormFiller {
  FormGuess fill(String text, {required RuleSet rules, required DateTime today, required Role role});
}

/// Matches site names, task names and a few synonyms, "today"/"tomorrow"
/// or a weekday, and a time such as "8", "8:30" or "14:00".
class RuleFormFiller implements FormFiller {
  const RuleFormFiller();

  /// Words that point to a task id, longest first.
  static const Map<String, String> _taskWords = {
    'blade delamination': 'blade_delamination_repair',
    'blade replacement': 'blade_replacement',
    'delamination': 'blade_delamination_repair',
    'blade repair': 'blade_delamination_repair',
    'replacement': 'blade_replacement',
    'replace': 'blade_replacement',
    'inspection': 'tower_inspection',
    'nacelle': 'tower_inspection',
    'inspect': 'tower_inspection',
    'tower': 'tower_inspection',
    'repair': 'blade_delamination_repair',
    'crane': 'crane_operation',
    'lift': 'crane_operation',
    'maintenance': 'major_corrective_maintenance',
    'corrective': 'major_corrective_maintenance',
    'access': 'site_access',
  };

  static const _weekdays = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];

  static String _plain(String s) => s
      .toLowerCase()
      .replaceAll('ä', 'a')
      .replaceAll('ö', 'o')
      .replaceAll('ü', 'u')
      .replaceAll('ß', 'ss');

  @override
  FormGuess fill(String text, {required RuleSet rules, required DateTime today, required Role role}) {
    final t = _plain(text);

    String? siteId;
    for (final s in rules.sites.values) {
      final name = _plain(s.label).split(' (').first;
      if (t.contains(name) || t.contains(s.id)) {
        siteId = s.id;
        break;
      }
    }

    String? taskId;
    final allowed = {
      for (final task in rules.tasks.values)
        if (role == Role.manager || task.role == role) task.id: task,
    };
    for (final task in allowed.values) {
      if (t.contains(_plain(task.label))) taskId = task.id;
    }
    if (taskId == null) {
      for (final e in _taskWords.entries) {
        if (t.contains(e.key) && allowed.containsKey(e.value)) {
          taskId = e.value;
          break;
        }
      }
    }

    DateTime? day;
    if (t.contains('tomorrow')) {
      day = today.add(const Duration(days: 1));
    } else if (t.contains('today')) {
      day = today;
    } else {
      for (var i = 0; i < 7; i++) {
        if (t.contains(_weekdays[i])) {
          final ahead = (i + 1 - today.weekday) % 7;
          day = today.add(Duration(days: ahead));
          break;
        }
      }
    }

    return FormGuess(siteId: siteId, taskId: taskId, day: day, startMinutes: _time(t));
  }

  /// "8:30", "from 8", "at 14", "8 am" → minutes since midnight, rounded to 10.
  static int? _time(String t) {
    int? hour, minute;
    final clock = RegExp(r'\b(\d{1,2})[:.](\d{2})\b').firstMatch(t);
    final afterWord = RegExp(r'\b(?:from|at|starting)\s+(\d{1,2})\s*(am|pm)?\b').firstMatch(t);
    final amPm = RegExp(r'\b(\d{1,2})\s*(am|pm)\b').firstMatch(t);
    String? suffix;
    if (clock != null) {
      hour = int.parse(clock.group(1)!);
      minute = int.parse(clock.group(2)!);
    } else if (afterWord != null) {
      hour = int.parse(afterWord.group(1)!);
      suffix = afterWord.group(2);
    } else if (amPm != null) {
      hour = int.parse(amPm.group(1)!);
      suffix = amPm.group(2);
    }
    if (hour == null) return null;
    if (suffix == 'pm' && hour < 12) hour += 12;
    if (suffix == 'am' && hour == 12) hour = 0;
    if (hour > 23 || (minute ?? 0) > 59) return null;
    return hour * 60 + ((minute ?? 0) ~/ 10) * 10;
  }
}

/// Lets a technician confirm without touching the screen.
abstract class HandsFreeConfirmation {
  void start(void Function() onConfirm);
  void stop();
}

/// Holding a volume button for about one second confirms. Works on Android,
/// where the app receives volume key events; elsewhere it does nothing.
class VolumeButtonHold implements HandsFreeConfirmation {
  void Function()? _onConfirm;
  Timer? _timer;

  bool _handle(KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.audioVolumeUp && key != LogicalKeyboardKey.audioVolumeDown) {
      return false;
    }
    if (event is KeyDownEvent) {
      _timer?.cancel();
      _timer = Timer(const Duration(seconds: 1), () => _onConfirm?.call());
    } else if (event is KeyUpEvent) {
      _timer?.cancel();
    }
    return true; // The volume does not change while the app listens.
  }

  @override
  void start(void Function() onConfirm) {
    stop();
    _onConfirm = onConfirm;
    HardwareKeyboard.instance.addHandler(_handle);
  }

  @override
  void stop() {
    _timer?.cancel();
    _onConfirm = null;
    HardwareKeyboard.instance.removeHandler(_handle);
  }
}
