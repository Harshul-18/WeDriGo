import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../data/people.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../../l10n/tr.dart';
import 'plan_parts.dart' show showLanguagePicker;

/// First launch, and "Restart setup" in Settings.
///
/// Step 1: name, phone and role. Step 2 depends on the role: a technician
/// picks their site manager, a manager picks their site. The role then
/// decides which screens the app shows.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  late final TextEditingController _name;
  late final TextEditingController _phone;
  int _step = 0;
  Role? _role;
  Person? _manager;
  String? _siteId;

  @override
  void initState() {
    super.initState();
    // Test values, or what was entered before "Restart setup": edit or keep.
    final app = context.read<AppState>();
    final before = app.previousProfile;
    _name = TextEditingController(text: (before ?? Profile.demo).name);
    _phone = TextEditingController(text: (before ?? Profile.demo).phone);
    if (before != null) {
      _role = before.role;
      for (final m in demoManagers) {
        if (m.name == before.managerName) _manager = m;
      }
      if (before.role == Role.manager) _siteId = app.form.siteId;
    }
    _name.addListener(() => setState(() {}));
    _phone.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  bool get _stepOneDone => _name.text.trim().isNotEmpty && _phone.text.trim().isNotEmpty && _role != null;

  bool get _stepTwoDone => _role == Role.manager ? _siteId != null : _manager != null;

  Future<void> _finish() async {
    final app = context.read<AppState>();
    final manager = _manager;
    final siteId = _role == Role.manager ? _siteId : manager?.siteId;
    if (siteId != null && app.rules.sites.containsKey(siteId)) app.changeSite(siteId);
    // Saving the profile makes the root screen show the app.
    await app.saveProfile(Profile(
      name: _name.text.trim(),
      phone: _phone.text.trim(),
      role: _role!,
      managerName: manager?.name ?? '',
      managerPhone: manager?.phone ?? '',
    ));
  }

  Widget _field(String label, TextEditingController controller, String hint, {TextInputType? keyboard}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(children: [
          SizedBox(width: 120, child: Text(label, style: AppText.body)),
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType: keyboard,
              textAlign: TextAlign.end,
              style: AppText.body,
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                hintText: hint,
                hintStyle: AppText.body.copyWith(color: AppColors.secondary),
              ),
            ),
          ),
        ]),
      );

  List<Widget> _stepOne() => [
        LargeTitle(tr('Welcome to WeDriGo'), subtitle: tr('Tell us who you are. Test values are filled in.')),
        // First, so the rest of setup is already in the chosen language.
        SectionHeader(tr('Language')),
        InsetCard(children: [
          ListRow(
            key: const ValueKey('setup-language'),
            title: tr('Language'),
            value: context.read<AppState>().language.label,
            chevron: true,
            onTap: () => showLanguagePicker(context),
          ),
        ]),
        SectionHeader(tr('You')),
        InsetCard(children: [
          _field(tr('Name'), _name, tr('Your name')),
          _field(tr('Phone'), _phone, '+49 151 …', keyboard: TextInputType.phone),
        ]),
        SectionHeader(tr('I am a…')),
        InsetCard(children: [
          for (final r in Role.values)
            ListRow(
              title: tr(r.label),
              detail: r == Role.technician
                  ? tr('I work on the turbines and check if a task is safe.')
                  : tr('I plan the week and assign jobs to technicians.'),
              checked: _role == r,
              onTap: () => setState(() => _role = r),
            ),
        ]),
        const SizedBox(height: 24),
        PillButton(tr('Continue'), onPressed: _stepOneDone ? () => setState(() => _step = 1) : null),
      ];

  List<Widget> _technicianStep() => [
        LargeTitle(tr('Your site manager'), subtitle: tr('They get your alerts and assign your jobs.')),
        const SizedBox(height: 8),
        InsetCard(children: [
          for (final m in demoManagers)
            ListRow(
              title: m.name,
              detail: '${m.phone} · ${context.read<AppState>().rules.sites[m.siteId]?.label ?? m.siteId}',
              checked: _manager == m,
              onTap: () => setState(() => _manager = m),
            ),
        ]),
        SectionFooter(tr('Demo people built into the app. There is no user database yet.')),
      ];

  List<Widget> _managerStep() => [
        LargeTitle(tr('Your site'), subtitle: tr('The site you plan for. You can change it on the Plan tab.')),
        const SizedBox(height: 8),
        InsetCard(children: [
          for (final s in context.read<AppState>().rules.sites.values)
            ListRow(
              title: s.label,
              checked: _siteId == s.id,
              onTap: () => setState(() => _siteId = s.id),
            ),
        ]),
      ];

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Android back on step 2 goes back to step 1.
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _step = 0);
      },
      child: Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 24),
            children: [
              if (_step == 0)
                ..._stepOne()
              else ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextLink(tr('‹ Back'), onTap: () => setState(() => _step = 0), style: AppText.body),
                ),
                if (_role == Role.manager) ..._managerStep() else ..._technicianStep(),
                const SizedBox(height: 24),
                PillButton(tr('Start'), onPressed: _stepTwoDone ? _finish : null),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
