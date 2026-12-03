import 'package:flutter/material.dart';

import '../theme.dart';
import '../../core/i18n.dart';

enum PillStyle { filled, tinted, plain }

/// A large rounded button, easy to hit with gloves.
class PillButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final PillStyle style;
  final Color color;
  final bool busy;

  const PillButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.style = PillStyle.filled,
    this.color = AppColors.accent,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final background = switch (style) {
      PillStyle.filled => color,
      PillStyle.tinted => color.withValues(alpha: 0.15),
      PillStyle.plain => Colors.transparent,
    };
    final foreground = style == PillStyle.filled ? Colors.white : color;
    return Opacity(
      opacity: enabled || busy ? 1 : 0.4,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(AppSizes.buttonRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppSizes.buttonRadius),
          onTap: enabled ? onPressed : null,
          child: SizedBox(
            height: AppSizes.buttonHeight,
            child: Center(
              child: busy
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: foreground),
                    )
                  : Text(t(label), style: AppText.headline.copyWith(color: foreground)),
            ),
          ),
        ),
      ),
    );
  }
}

/// A grey rounded value that opens a picker, e.g. "Tomorrow" or "08:00".
/// The visible pill stays compact; the touch target is 48 dp tall.
class PickerPill extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const PickerPill(this.label, {super.key, this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSizes.touch),
            child: Align(
              widthFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(color: AppColors.fill, borderRadius: BorderRadius.circular(10)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Text(
                    t(label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body.copyWith(fontFeatures: tabularFigures),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// A blue text link, e.g. "…or describe it".
class TextLink extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final TextStyle style;

  const TextLink(this.label, {super.key, this.onTap, this.style = AppText.subhead});

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(t(label), style: style.copyWith(color: AppColors.accent)),
        ),
      );
}
