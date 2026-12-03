import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/start_picker.dart';
import 'plan_parts.dart';
import 'plan_screen.dart' show FormRow;
import 'result_screen.dart';
import '../../l10n/tr.dart';

/// The technician's Plan tab: task, site and start, then the Check button,
/// which opens the result screen.
class TechnicianPlanScreen extends StatefulWidget {
  const TechnicianPlanScreen({super.key});

  @override
  State<TechnicianPlanScreen> createState() => _TechnicianPlanScreenState();
}

class _TechnicianPlanScreenState extends State<TechnicianPlanScreen> {
  bool _busy = false;

  /// One button for the start: calendar on top, time below, in one dialog.
  Future<void> _pickStart(AppState app) async {
    final f = app.form;
    final days = app.pickerDays(app.siteById(f.siteId));
    final choice = await showStartPicker(
      context,
      day: f.day,
      minutes: f.startMinutes,
      firstDate: days.first,
      lastDate: days.last,
      today: app.clock.today,
    );
    if (choice == null || !mounted) return;
    app.update(() {
      f.day = choice.day;
      f.startMinutes = choice.minutes;
    });
  }

  Future<void> _check(AppState app) async {
    setState(() => _busy = true);
    try {
      final result = await app.checkTechnicianForm();
      if (!mounted) return;
      setState(() => _busy = false);
      Navigator.of(context, rootNavigator: true)
          .push(MaterialPageRoute<void>(builder: (_) => ResultScreen(result: result)));
    } catch (e) {
      if (mounted) showMessage(context, tr('Could not check'), describeCheckError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final f = app.form;
    return PlanPage(
      whenRow: FormRow(
        tr('Start'),
        trailing: PickerPill(
          key: const ValueKey('start-picker'),
          '${formatRelativeDay(f.day, app.clock.today)}, ${formatMinutes(f.startMinutes)}',
          onTap: () => _pickStart(app),
        ),
      ),
      below: const [],
      sheet: null,
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 12),
        child: PillButton(
          tr('Check'),
          key: const ValueKey('check-button'),
          busy: _busy,
          onPressed: app.planTask == null ? null : () => _check(app),
        ),
      ),
    );
  }
}
