import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/engine.dart';
import '../../core/format.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/sheets.dart';

Future<void> showAssignSheet(BuildContext context, Assessment a) =>
    showAppSheet<void>(context, (_) => _AssignSheet(a));

/// Pick a technician for a day's work slot. Busy technicians are greyed out.
class _AssignSheet extends StatefulWidget {
  final Assessment a;

  const _AssignSheet(this.a);

  @override
  State<_AssignSheet> createState() => _AssignSheetState();
}

class _AssignSheetState extends State<_AssignSheet> {
  String? _person;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final slot = widget.a.workSlot!;
    final me = app.profile?.name;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSizes.page),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader('Assign job'),
          Text(
            '${widget.a.task.label} · ${formatDay(slot.start)} · ${formatSlot(slot.start, slot.end)}',
            style: AppText.subhead,
          ),
          const SizedBox(height: 16),
          InsetCard(children: [
            for (final name in app.assignablePeople)
              () {
                final busy = app.busyReason(name, slot);
                // Only what matters for the choice: busy, or this phone.
                final detail = [if (name == me) 'This phone, for testing', ?busy].join(' · ');
                return ListRow(
                  title: name,
                  detail: detail.isEmpty ? null : detail,
                  enabled: busy == null,
                  checked: name == _person,
                  onTap: () => setState(() => _person = name),
                );
              }(),
          ]),
          const SizedBox(height: 24),
          PillButton(
            _person == null ? 'Choose a technician' : 'Assign to $_person',
            onPressed: _person == null
                ? null
                : () async {
                    final person = _person!;
                    final messenger = ScaffoldMessenger.of(context);
                    final job = await app.assign(widget.a, person);
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    messenger
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(
                        content: Text('Assigned to $person.'),
                        duration: const Duration(seconds: 6),
        persist: false, // never cover the status card for long
                        action: SnackBarAction(
                          label: 'Undo',
                          textColor: Colors.white,
                          onPressed: () => app.unassign(job.id),
                        ),
                      ));
                  },
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
