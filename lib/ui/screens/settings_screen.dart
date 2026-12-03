import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import 'active_task_screen.dart' show callNumber;
import 'decision_log_screen.dart';
import '../../l10n/tr.dart';

/// A phone number: at least 3 digits; only digits, spaces, +, -, ( and ).
bool isPhoneNumber(String s) =>
    RegExp(r'^\+?[0-9 ()\-]+$').hasMatch(s.trim()) &&
    RegExp(r'[0-9]').allMatches(s).length >= 3;

Future<void> _editSupervisorPhone(BuildContext context, AppState app, String current) async {
  final number = await showDialog<String>(
    context: context,
    builder: (_) => _PhoneDialog(current),
  );
  if (number != null) await app.setSupervisorPhone(number);
}

class _PhoneDialog extends StatefulWidget {
  final String initial;

  const _PhoneDialog(this.initial);

  @override
  State<_PhoneDialog> createState() => _PhoneDialogState();
}

class _PhoneDialogState extends State<_PhoneDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final text = _controller.text.trim();
    // Empty removes the number.
    if (text.isNotEmpty && !isPhoneNumber(text)) {
      setState(() => _error = tr('Use digits, spaces and an optional + at the start.'));
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
        title: Text(tr('Supervisor phone'), style: AppText.headline),
        content: TextField(
          key: const ValueKey('supervisor-phone-field'),
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          style: AppText.body,
          decoration: InputDecoration(
            labelText: tr('Phone number'),
            hintText: '+49 151 0000 0103',
            errorText: _error,
          ),
          onSubmitted: (_) => _save(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
          TextButton(
            key: const ValueKey('supervisor-phone-save'),
            onPressed: _save,
            child: Text(tr('Save')),
          ),
        ],
      );
}

/// Under the settings gear: who you are, the decision log, and debug tools
/// to switch role or run the setup again.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  void _backToStart(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final p = app.profile;
    if (p == null) return const SizedBox.shrink();
    final technician = p.role == Role.technician;
    final other = technician ? Role.manager : Role.technician;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 24),
          children: [
            BackLink(tr('Plan')),
            LargeTitle(tr('Settings')),
            SectionHeader(tr('You')),
            InsetCard(children: [
              ListRow(title: tr('Name'), value: p.name),
              ListRow(title: tr('Phone'), value: p.phone),
              ListRow(title: tr('Role'), value: tr(p.role.label)),
              if (technician)
                ListRow(
                  title: tr('Site manager'),
                  value: p.managerName.isEmpty ? tr('None') : p.managerName,
                ),
            ]),
            if (technician) ...[
              SectionHeader(tr('Supervisor')),
              InsetCard(children: [
                ListRow(
                  key: const ValueKey('supervisor-phone'),
                  title: tr('Supervisor phone'),
                  value: p.managerPhone.isEmpty ? tr('Add number') : p.managerPhone,
                  chevron: true,
                  onTap: () => _editSupervisorPhone(context, app, p.managerPhone),
                ),
                ListRow(
                  key: const ValueKey('call-supervisor'),
                  title: p.managerName.isEmpty ? tr('Call supervisor') : trf('Call supervisor ({0})', [p.managerName]),
                  titleStyle: AppText.body.copyWith(fontWeight: FontWeight.w600),
                  leading: const Icon(Icons.phone, color: AppColors.goIcon),
                  enabled: p.managerPhone.isNotEmpty,
                  onTap: () => callNumber(context, p.managerPhone),
                ),
              ]),
              SectionFooter(
                p.managerPhone.isEmpty
                    ? tr('Add a number to call your supervisor from here and from the active task.')
                    : tr('Opens your phone app with the number filled in.'),
              ),
            ],
            SectionHeader(tr('Forecast')),
            InsetCard(children: [
              ListRow(
                title: tr('Detailed nearby weather (slow)'),
                detail: tr('Checks the weather around the site on the finest grid. Off: a quick check that answers in a few seconds.'),
                trailing: Switch.adaptive(
                  key: const ValueKey('detailed-nearby'),
                  value: app.detailedNearbyWeather,
                  onChanged: app.setDetailedNearbyWeather,
                ),
              ),
            ]),
            SectionHeader(tr('Records')),
            InsetCard(children: [
              ListRow(
                title: tr('Decision log'),
                chevron: true,
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const DecisionLogScreen())),
              ),
            ]),
            SectionHeader(tr('Debug')),
            InsetCard(children: [
              ListRow(
                title: tr('Developer mode'),
                detail: tr('A bar at the top switches between site manager and technician.'),
                trailing: Switch.adaptive(
                  key: const ValueKey('developer-mode'),
                  value: app.developerMode,
                  onChanged: app.setDeveloperMode,
                ),
              ),
              ListRow(
                title: trf('Switch to {0} view', [inSentence(tr(other.label))]),
                chevron: true,
                onTap: () async {
                  _backToStart(context);
                  await app.switchRole();
                },
              ),
              ListRow(
                title: tr('Restart setup'),
                detail: tr('Back to the welcome screen. Jobs and the log are kept.'),
                chevron: true,
                onTap: () async {
                  _backToStart(context);
                  await app.restartSetup();
                },
              ),
            ]),
            SectionFooter(tr('For testing only. In real use each person has one role.')),
          ],
        ),
      ),
    );
  }
}
