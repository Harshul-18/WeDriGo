import 'package:flutter/material.dart';

import '../../core/engine.dart';
import '../theme.dart';

Color verdictColor(Decision d) => switch (d) {
      Decision.go => AppColors.go,
      Decision.delay => AppColors.delay,
      Decision.noGo => AppColors.noGo,
    };

/// A small coloured pill: GO, DELAY or NO-GO.
class VerdictBadge extends StatelessWidget {
  final Decision? decision;

  const VerdictBadge(this.decision, {super.key});

  @override
  Widget build(BuildContext context) {
    final d = decision;
    final color = d == null ? AppColors.grey : verdictColor(d);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Text(
        d == null ? 'NO DATA' : d.label.toUpperCase(),
        style: const TextStyle(fontFamily: 'Inter', fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
  }
}
