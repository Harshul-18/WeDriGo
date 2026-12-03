import 'package:flutter/material.dart';

import '../theme.dart';
import 'buttons.dart';
import '../../l10n/tr.dart';

/// A manager notice: a bordered card with an icon and title, one line of
/// detail and an action button. Above the Plan form (requests, a missing
/// second technician) and at the top of Schedule.
class NoticeCard extends StatelessWidget {
  final String title;
  final String detail;
  final String actionLabel;
  final Key? actionKey;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;

  /// A missing second technician: a people icon instead of the bell.
  final bool staffing;

  const NoticeCard({
    super.key,
    required this.title,
    required this.detail,
    required this.actionLabel,
    this.actionKey,
    required this.onAction,
    this.onDismiss,
    this.staffing = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.accent, width: 1.5),
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                staffing
                    ? Icons.group_add_rounded
                    : Icons.notifications_active_rounded,
                size: 22,
                color: AppColors.text,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: AppText.headline)),
            ],
          ),
          const SizedBox(height: 4),
          Text(detail, style: AppText.subhead),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: PillButton(
                  actionLabel,
                  key: actionKey,
                  style: onAction == null ? PillStyle.tinted : PillStyle.filled,
                  onPressed: onAction,
                ),
              ),
              if (onDismiss != null) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: onDismiss,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.secondary,
                    textStyle: AppText.headline,
                  ),
                  child: Text(tr('Dismiss')),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
