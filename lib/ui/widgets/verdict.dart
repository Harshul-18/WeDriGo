import 'package:flutter/material.dart';

import '../../core/engine.dart';
import '../theme.dart';
import '../../l10n/tr.dart';

/// The glare-proof fill for a verdict. Black text on it reads at 8:1 or
/// better; white text on the light status tones did not (2.2:1 on green).
Color verdictColor(Decision d) => switch (d) {
      Decision.go => AppColors.goFill,
      Decision.delay => AppColors.delayFill,
      Decision.noGo => AppColors.noGoFill,
    };

/// A small coloured pill: GO, DELAY or NO-GO.
class VerdictBadge extends StatelessWidget {
  final Decision? decision;

  const VerdictBadge(this.decision, {super.key});

  @override
  Widget build(BuildContext context) {
    final d = decision;
    final color = d == null ? AppColors.greyFill : verdictColor(d);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Text(
        d == null ? tr('NO DATA') : tr(d.label.toUpperCase()),
        style: const TextStyle(fontFamily: 'Inter', fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.text),
      ),
    );
  }
}
