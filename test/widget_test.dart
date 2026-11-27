import 'package:flutter_test/flutter_test.dart';
import 'package:wedrigo/engine.dart';
import 'package:wedrigo/main.dart';
import 'package:wedrigo/rules.dart';
import 'package:wedrigo/weather.dart';

List<WeatherRow> _makeRows({
  required DateTime start,
  required int count,
  double ws = 5.0,
}) {
  return List.generate(count, (i) {
    return WeatherRow(
      time: start.add(Duration(minutes: 10 * i)),
      values: {
        'ws_100m': ws,
        'wg_100m': ws + 1,
        'lpi': 0.0,
        'tp': 0.0,
        't_2m': 5.0,
        'r_50m': 70.0,
      },
    );
  });
}

void main() {
  final site = sites['osnabrueck']!;
  final task = taskRules['blade_delamination_repair']!;

  test('returns Go when planned 3h fits inside safe window', () {
    final start = DateTime.utc(2025, 1, 1, 8, 0);
    final rows = _makeRows(start: start, count: 18, ws: 6.0);
    final result = evaluateSafety(
      rows: rows,
      task: task,
      site: site,
      plannedStartUtc: start,
    );
    expect(result.decision, Decision.go);
    expect(result.bestWindow, isNotNull);
  });

  test('returns Delay when planned time is unsafe but later window exists', () {
    final start = DateTime.utc(2025, 1, 1, 0, 0);
    final rows = [
      ..._makeRows(start: start, count: 6, ws: 15.0),
      ..._makeRows(
        start: start.add(const Duration(hours: 1)),
        count: 18,
        ws: 6.0,
      ),
    ];
    final result = evaluateSafety(
      rows: rows,
      task: task,
      site: site,
      plannedStartUtc: start,
    );
    expect(result.decision, Decision.delay);
    expect(result.bestWindow?.start, start.add(const Duration(hours: 1)));
  });

  test('returns No-Go when no 3h safe window exists', () {
    final start = DateTime.utc(2025, 1, 1, 0, 0);
    final rows = _makeRows(start: start, count: 18, ws: 18.0);
    final result = evaluateSafety(
      rows: rows,
      task: task,
      site: site,
      plannedStartUtc: start,
    );
    expect(result.decision, Decision.noGo);
    expect(result.bestWindow, isNull);
  });

  testWidgets('renders WeDriGo screen', (tester) async {
    await tester.pumpWidget(const WindSafetyApp());
    expect(find.text('WeDriGo'), findsOneWidget);
    expect(find.text('Check'), findsOneWidget);
  });
}
