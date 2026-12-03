import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import 'active_task_screen.dart' show callNumber;
import 'decision_log_screen.dart';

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
      setState(() => _error = 'Use digits, spaces and an optional + at the start.');
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
        title: const Text('Supervisor phone', style: AppText.headline),
        content: TextField(
          key: const ValueKey('supervisor-phone-field'),
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          style: AppText.body,
          decoration: InputDecoration(
            labelText: 'Phone number',
            hintText: '+49 151 0000 0103',
            errorText: _error,
          ),
          onSubmitted: (_) => _save(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          TextButton(
            key: const ValueKey('supervisor-phone-save'),
            onPressed: _save,
            child: const Text('Save'),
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
            const BackLink('Plan'),
            const LargeTitle('Settings'),
            const SectionHeader('You'),
            InsetCard(children: [
              ListRow(title: 'Name', value: p.name),
              ListRow(title: 'Phone', value: p.phone),
              ListRow(title: 'Role', value: p.role.label),
              if (technician)
                ListRow(
                  title: 'Site manager',
                  value: p.managerName.isEmpty ? 'None' : p.managerName,
                ),
            ]),
            if (technician) ...[
              const SectionHeader('Supervisor'),
              InsetCard(children: [
                ListRow(
                  key: const ValueKey('supervisor-phone'),
                  title: 'Supervisor phone',
                  value: p.managerPhone.isEmpty ? 'Add number' : p.managerPhone,
                  chevron: true,
                  onTap: () => _editSupervisorPhone(context, app, p.managerPhone),
                ),
                ListRow(
                  key: const ValueKey('call-supervisor'),
                  title: p.managerName.isEmpty ? 'Call supervisor' : 'Call supervisor (${p.managerName})',
                  titleStyle: AppText.body.copyWith(fontWeight: FontWeight.w600),
                  leading: const Icon(Icons.phone, color: AppColors.goIcon),
                  enabled: p.managerPhone.isNotEmpty,
                  onTap: () => callNumber(context, p.managerPhone),
                ),
              ]),
              SectionFooter(
                p.managerPhone.isEmpty
                    ? 'Add a number to call your supervisor from here and from the active task.'
                    : 'Opens your phone app with the number filled in.',
              ),
            ],
            const SectionHeader('Forecast'),
            InsetCard(children: [
              ListRow(
                title: 'Detailed nearby weather (slow)',
                detail: 'Checks the weather around the site on the finest grid. '
                    'Off: a quick check that answers in a few seconds.',
                trailing: Switch.adaptive(
                  key: const ValueKey('detailed-nearby'),
                  value: app.detailedNearbyWeather,
                  onChanged: app.setDetailedNearbyWeather,
                ),
              ),
            ]),
            const SectionHeader('Records'),
            InsetCard(children: [
              ListRow(
                title: 'Decision log',
                chevron: true,
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const DecisionLogScreen())),
              ),
            ]),
            const SectionHeader('Debug'),
            InsetCard(children: [
              ListRow(
                title: 'Developer mode',
                detail: 'A bar at the top switches between site manager and technician.',
                trailing: Switch.adaptive(
                  key: const ValueKey('developer-mode'),
                  value: app.developerMode,
                  onChanged: app.setDeveloperMode,
                ),
              ),
              ListRow(
                title: 'Switch to ${other.label.toLowerCase()} view',
                chevron: true,
                onTap: () async {
                  _backToStart(context);
                  await app.switchRole();
                },
              ),
              ListRow(
                title: 'Restart setup',
                detail: 'Back to the welcome screen. Jobs and the log are kept.',
                chevron: true,
                onTap: () async {
                  _backToStart(context);
                  await app.restartSetup();
                },
              ),
            ]),
            const SectionFooter('For testing only. In real use each person has one role.'),
          ],
        ),
      ),
    );
  }
}
