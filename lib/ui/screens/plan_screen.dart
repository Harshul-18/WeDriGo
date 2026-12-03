import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import 'manager_plan_screen.dart';
import 'technician_plan_screen.dart';
import '../../l10n/tr.dart';

/// "Needs 3 h of suitable weather · 20 min to get down".
String needsText(TaskRule t) =>
    trf('{0} · {1} to get down', [t.window == null ? tr('Needs the whole working period') : trf('Needs {0} of suitable weather', [formatDuration(t.window!)]), formatDuration(t.getDown)]);

/// The Plan tab: the same layout for both roles (see plan_parts.dart).
class PlanScreen extends StatelessWidget {
  const PlanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final manager = context.select<AppState, bool>((a) => a.role == Role.manager);
    return manager ? const ManagerPlanScreen() : const TechnicianPlanScreen();
  }
}

/// Site menu: shows the site name with up/down arrows.
class SiteMenu extends StatelessWidget {
  final String siteId;
  final ValueChanged<String> onChanged;

  const SiteMenu({super.key, required this.siteId, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return PopupMenuButton<String>(
      color: AppColors.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final s in app.availableSites)
          PopupMenuItem(
            value: s.id,
            child: Row(children: [
              SizedBox(
                width: 28,
                child: s.id == siteId ? const Icon(Icons.check, size: 20, color: AppColors.accent) : null,
              ),
              Flexible(child: Text(s.label, style: AppText.body)),
            ]),
          ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              app.siteById(siteId).label,
              overflow: TextOverflow.ellipsis,
              style: AppText.body.copyWith(color: AppColors.secondary),
            ),
          ),
          const Icon(Icons.unfold_more, color: AppColors.secondary, size: 20),
        ],
      ),
    );
  }
}

/// A row with a title on the left and controls on the right.
class FormRow extends StatelessWidget {
  final String title;
  final Widget trailing;
  final String? detail;

  const FormRow(this.title, {super.key, required this.trailing, this.detail});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSizes.rowHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppText.body),
                    if (detail != null) Text(detail!, style: AppText.caption),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Right-aligned; long values (site names) shrink with an ellipsis.
              Expanded(flex: 3, child: Align(alignment: Alignment.centerRight, child: trailing)),
            ],
          ),
        ),
      );
}
