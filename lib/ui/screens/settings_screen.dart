import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../../core/i18n.dart';
import 'assistant_screen.dart';
import 'decision_log_screen.dart';
import 'plan_parts.dart' show showLanguagePicker;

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
            const SectionHeader('Language'),
            InsetCard(children: [
              ListRow(
                title: 'Language',
                value: app.languageChoice == 'phone'
                    ? '${t('Phone language')} (${appLanguages[AppState.phoneLanguage]})'
                    : appLanguages[app.languageChoice]!,
                chevron: true,
                onTap: () => showLanguagePicker(context),
              ),
            ]),
            const SectionHeader('Assistant'),
            InsetCard(children: [
              ListRow(
                title: 'Offline assistant',
                chevron: true,
                onTap: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const AssistantScreen())),
              ),
              // All AI calls so far, also after the app restarts.
              ListRow(title: 'Input tokens', value: '${app.ai.tokensIn}'),
              ListRow(title: 'Output tokens', value: '${app.ai.tokensOut}'),
              ListRow(title: 'Reset token count', onTap: () => app.ai.resetTokens()),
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
