import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'engine.dart';
import 'rules.dart';
import 'weather.dart';

const String _cacheKey = 'last_safety_result';

void main() {
  runApp(const WindSafetyApp());
}

class WindSafetyApp extends StatelessWidget {
  const WindSafetyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WeDriGo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
      ),
      home: const SafetyCheckScreen(),
    );
  }
}

class SafetyCheckScreen extends StatefulWidget {
  const SafetyCheckScreen({super.key});

  @override
  State<SafetyCheckScreen> createState() => _SafetyCheckScreenState();
}

class _SafetyCheckScreenState extends State<SafetyCheckScreen> {
  String _selectedSiteId = sites.keys.first;
  String _selectedTaskId = 'blade_delamination_repair';
  DateTime _selectedDate = DateTime.utc(2025, 1, 1);
  TimeOfDay _selectedTime = const TimeOfDay(hour: 8, minute: 0);

  bool _loading = false;
  bool _fromCache = false;
  String? _error;
  SafetyResult? _result;

  @override
  void initState() {
    super.initState();
    _loadCached();
  }

  Future<void> _loadCached() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null) return;
    try {
      final cached = SafetyResult.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (mounted) {
        setState(() {
          _result = cached;
          _fromCache = true;
        });
      }
    } catch (_) {
      // Ignore corrupt cache entries.
    }
  }

  Future<void> _saveCached(SafetyResult result) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, jsonEncode(result.toJson()));
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2025, 1, 1),
      lastDate: DateTime(2025, 12, 31),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = DateTime.utc(picked.year, picked.month, picked.day);
      });
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime,
    );
    if (picked != null) {
      setState(() => _selectedTime = picked);
    }
  }

  Future<void> _runCheck() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final site = sites[_selectedSiteId]!;
    final task = taskRules[_selectedTaskId]!;
    final dayStart = DateTime.utc(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
    );
    final plannedStart = dayStart.add(
      Duration(hours: _selectedTime.hour, minutes: _selectedTime.minute),
    );

    try {
      final checkedAt = DateTime.now().toUtc();
      final rows = await fetchWeather(
        lat: site.lat,
        lon: site.lon,
        from: dayStart,
        to: dayStart.add(const Duration(hours: 24)),
      );
      var result = evaluateSafety(
        rows: rows,
        task: task,
        site: site,
        plannedStartUtc: plannedStart,
        nowUtc: checkedAt,
      );
      if (result.yellowWarning != null) {
        try {
          final alternateDaysStart = dayStart.add(const Duration(days: 1));
          final alternateRows = await fetchWeather(
            lat: site.lat,
            lon: site.lon,
            from: alternateDaysStart,
            to: alternateDaysStart.add(const Duration(days: 7)),
          );
          result = result.withRescheduleOutcome(
            suggestedStart: findRescheduleStart(
              rows: alternateRows,
              task: task,
              notBeforeUtc: checkedAt.add(const Duration(hours: 6)),
            ),
          );
        } catch (e) {
          result = result.withRescheduleOutcome(searchError: e.toString());
        }
      }
      await _saveCached(result);
      if (mounted) {
        setState(() {
          _result = result;
          _fromCache = false;
        });
      }
    } catch (e) {
      await _loadCached();
      if (mounted) {
        setState(() {
          _error = _result != null
              ? 'Offline or API error — showing cached result.'
              : 'Failed to fetch weather: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  String _formatDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _formatTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} UTC';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('WeDriGo')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _selectedSiteId,
              decoration: const InputDecoration(
                labelText: 'Site',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final s in sites.values)
                  DropdownMenuItem(value: s.id, child: Text(s.label)),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _selectedSiteId = v);
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _selectedTaskId,
              decoration: const InputDecoration(
                labelText: 'Task',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final t in taskRules.values)
                  DropdownMenuItem(value: t.id, child: Text(t.label)),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _selectedTaskId = v);
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today),
                    label: Text(_formatDate(_selectedDate)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickTime,
                    icon: const Icon(Icons.access_time),
                    label: Text(_formatTime(_selectedTime)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _loading ? null : _runCheck,
              child: _loading
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Check'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_result != null) ...[
              const SizedBox(height: 20),
              _ResultCard(
                result: _result!,
                fromCache: _fromCache,
                onUseSuggestion: _result!.suggestedRescheduleStart == null
                    ? null
                    : () {
                        final suggestion = _result!.suggestedRescheduleStart!;
                        setState(() {
                          _selectedDate = DateTime.utc(
                            suggestion.year,
                            suggestion.month,
                            suggestion.day,
                          );
                          _selectedTime = TimeOfDay(
                            hour: suggestion.hour,
                            minute: suggestion.minute,
                          );
                        });
                      },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  final SafetyResult result;
  final bool fromCache;
  final VoidCallback? onUseSuggestion;

  const _ResultCard({
    required this.result,
    required this.fromCache,
    required this.onUseSuggestion,
  });

  Color _badgeColor(Decision d) => switch (d) {
        Decision.go => Colors.green.shade700,
        Decision.delay => Colors.orange.shade800,
        Decision.noGo => Colors.red.shade700,
      };

  @override
  Widget build(BuildContext context) {
    final badgeColor = _badgeColor(result.decision);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: badgeColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                result.decision.label.toUpperCase(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Safe window: ${result.bestWindow?.formatUtc() ?? 'None'}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(result.reason),
            if (result.yellowWarning != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'YELLOW WARNING',
                      style: TextStyle(
                        color: Colors.amber.shade900,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(result.yellowWarning!),
                    if (result.suggestedRescheduleStart != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Suggested alternative: '
                        '${_formatUtcDateTime(result.suggestedRescheduleStart!)}',
                      ),
                      TextButton(
                        onPressed: onUseSuggestion,
                        child: const Text('Use suggested time'),
                      ),
                    ] else if (result.rescheduleSearchError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Could not check alternate days: '
                        '${result.rescheduleSearchError}',
                      ),
                    ] else ...[
                      const SizedBox(height: 8),
                      const Text(
                        'No safe alternative found in the next 7 days of available data.',
                      ),
                    ],
                  ],
                ),
              ),
            ],
            if (fromCache) ...[
              const SizedBox(height: 8),
              Text(
                'Cached result (${result.siteLabel} • ${result.taskLabel})',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatUtcDateTime(DateTime time) {
    final utc = time.toUtc();
    final date =
        '${utc.year}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')}';
    final clock =
        '${utc.hour.toString().padLeft(2, '0')}:${utc.minute.toString().padLeft(2, '0')}';
    return '$date $clock UTC';
  }
}
