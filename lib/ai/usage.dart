// Token use of the on-device AI, and what it would cost on a cloud API.
// Gemma's tokenizer differs from Claude's, so the counts are estimates
// (expect roughly ±25%).

import '../core/config.dart';
import 'on_device_ai.dart';

class UsageRow {
  final String kind;
  final int calls;
  final int inTokens; // photos included
  final int outTokens;
  final double audioMinutes;

  const UsageRow(this.kind, this.calls, this.inTokens, this.outTokens, this.audioMinutes);

  /// US$ on [model] (a key of [apiPrices]).
  double cost(String model) {
    final (inPrice, outPrice) = apiPrices[model]!;
    return (inTokens * inPrice + outTokens * outPrice) / 1e6;
  }

  int get perCallIn => calls == 0 ? 0 : inTokens ~/ calls;
  int get perCallOut => calls == 0 ? 0 : outTokens ~/ calls;
}

/// One row per kind of call ("agent", "form", …) and a "Total" row last.
List<UsageRow> usageByKind(List<AiCall> calls) {
  final rows = <UsageRow>[];
  for (final kind in {for (final c in calls) c.kind}) {
    final mine = [for (final c in calls) if (c.kind == kind) c];
    rows.add(UsageRow(
      kind,
      mine.length,
      mine.fold(0, (s, c) => s + c.inTokens + c.images * apiTokensPerPhoto),
      mine.fold(0, (s, c) => s + c.outTokens),
      mine.fold(0.0, (s, c) => s + c.audioSeconds) / 60,
    ));
  }
  rows.add(UsageRow(
    'Total',
    calls.length,
    rows.fold(0, (s, r) => s + r.inTokens),
    rows.fold(0, (s, r) => s + r.outTokens),
    rows.fold(0.0, (s, r) => s + r.audioMinutes),
  ));
  return rows;
}

/// The rows as CSV, to paste into a spreadsheet.
String usageCsv(List<UsageRow> rows) => [
      'kind,calls,input_tokens,output_tokens,avg_in,avg_out,audio_min,${apiPrices.keys.map((m) => '"$m US\$"').join(',')}',
      for (final r in rows)
        '${r.kind},${r.calls},${r.inTokens},${r.outTokens},${r.perCallIn},${r.perCallOut},'
            '${r.audioMinutes.toStringAsFixed(2)},${apiPrices.keys.map((m) => r.cost(m).toStringAsFixed(5)).join(',')}',
    ].join('\n');
