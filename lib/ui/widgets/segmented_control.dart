import 'package:flutter/material.dart';

import '../theme.dart';
import '../../core/i18n.dart';

/// Options on a light grey track; the selected one sits on a white thumb.
class SegmentedControl<T> extends StatelessWidget {
  final List<T> values;
  final String Function(T value) label;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool compact;

  const SegmentedControl({
    super.key,
    required this.values,
    required this.label,
    required this.selected,
    required this.onChanged,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final height = compact ? 32.0 : 36.0;
    return Container(
      height: height,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: AppColors.fill, borderRadius: BorderRadius.circular(9)),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          for (final v in values)
            _maybeExpanded(
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(v),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 8),
                  alignment: Alignment.center,
                  decoration: v == selected
                      ? BoxDecoration(
                          color: AppColors.card,
                          borderRadius: BorderRadius.circular(7),
                          boxShadow: const [
                            BoxShadow(color: Color(0x1F000000), blurRadius: 4, offset: Offset(0, 2)),
                          ],
                        )
                      : null,
                  child: Text(
                    t(label(v)),
                    style: AppText.footnote.copyWith(
                      color: AppColors.text,
                      fontWeight: v == selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _maybeExpanded(Widget child) => compact ? child : Expanded(child: child);
}
