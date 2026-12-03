import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import 'app_time_section.dart';
import 'assistant_screen.dart' show AssistantScreen, aiStatusText;
import 'decision_log_screen.dart';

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
            const SectionHeader('Records'),
            InsetCard(children: [
              ListRow(
                title: 'Decision log',
                chevron: true,
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const DecisionLogScreen())),
              ),
            ]),
            const SectionHeader('Assistant'),
            InsetCard(children: [
              ListRow(
                title: 'Offline assistant',
                value: aiStatusText(app.ai),
                chevron: true,
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const AssistantScreen())),
              ),
            ]),
            const AppTimeSection(),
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
