import 'package:flutter/material.dart';
import '../../core/i18n.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../data/people.dart';
import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';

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
          SizedBox(width: 120, child: Text(t(label), style: AppText.body)),
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType: keyboard,
              textAlign: TextAlign.end,
              style: AppText.body,
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                hintText: t(hint),
                hintStyle: AppText.body.copyWith(color: AppColors.secondary),
              ),
            ),
          ),
        ]),
      );

  List<Widget> _stepOne() => [
        const LargeTitle('Welcome to WeDriGo', subtitle: 'Tell us who you are. Test values are filled in.'),
        const SectionHeader('You'),
        InsetCard(children: [
          _field('Name', _name, 'Your name'),
          _field('Phone', _phone, '+49 151 …', keyboard: TextInputType.phone),
        ]),
        const SectionHeader('I am a…'),
        InsetCard(children: [
          for (final r in Role.values)
            ListRow(
              title: r.label,
              detail: r == Role.technician
                  ? 'I work on the turbines and check if a task is safe.'
                  : 'I plan the week and assign jobs to technicians.',
              checked: _role == r,
              onTap: () => setState(() => _role = r),
            ),
        ]),
        const SizedBox(height: 24),
        PillButton('Continue', onPressed: _stepOneDone ? () => setState(() => _step = 1) : null),
      ];

  List<Widget> _technicianStep() => [
        const LargeTitle('Your site manager', subtitle: 'They get your alerts and assign your jobs.'),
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
        const SectionFooter('Demo people built into the app. There is no user database yet.'),
      ];

  List<Widget> _managerStep() => [
        const LargeTitle('Your site', subtitle: 'The site you plan for. You can change it on the Plan tab.'),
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
                  child: TextLink('‹ ${t('Back')}', onTap: () => setState(() => _step = 0), style: AppText.body),
                ),
                if (_role == Role.manager) ..._managerStep() else ..._technicianStep(),
                const SizedBox(height: 24),
                PillButton('Start', onPressed: _stepTwoDone ? _finish : null),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
