import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/segmented_control.dart';
import 'app_time_section.dart';
import 'assistant_screen.dart';
import 'decision_log_screen.dart';
import '../../core/i18n.dart';

/// The profile. Shown once on first launch, later under the settings gear.
class ProfileScreen extends StatefulWidget {
  final bool firstLaunch;

  const ProfileScreen({super.key, required this.firstLaunch});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _supervisor;
  late final TextEditingController _managerName;
  late final Map<String, TextEditingController> _leads;
  late String _crew;
  late int _descent;

  @override
  void initState() {
    super.initState();
    final p = context.read<AppState>().profile ?? Profile.demo;
    _name = TextEditingController(text: p.name);
    _phone = TextEditingController(text: p.phone);
    _supervisor = TextEditingController(text: p.supervisorPhone);
    _managerName = TextEditingController(text: p.managerName);
    _leads = {
      for (final crew in crewNames)
        crew: TextEditingController(text: p.crewLeads[crew] ?? Profile.demo.crewLeads[crew]),
    };
    _crew = p.crew;
    _descent = p.descentMinutes;
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _supervisor.dispose();
    _managerName.dispose();
    for (final c in _leads.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final app = context.read<AppState>();
    await app.saveProfile(Profile(
      name: _name.text.trim().isEmpty ? Profile.demo.name : _name.text.trim(),
      crew: _crew,
      phone: _phone.text.trim(),
      supervisorPhone: _supervisor.text.trim(),
      descentMinutes: _descent,
      managerName: _managerName.text.trim().isEmpty ? Profile.demo.managerName : _managerName.text.trim(),
      crewLeads: {for (final e in _leads.entries) e.key: e.value.text.trim()},
    ));
    if (!mounted) return;
    if (widget.firstLaunch) return; // RootScreen switches to the app by itself.
    Navigator.of(context).pop();
    showToast(context, 'Profile saved');
  }

  Widget _field(String label, TextEditingController controller, {TextInputType? keyboard}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(children: [
          SizedBox(width: 120, child: Text(t(label), style: AppText.body)),
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType: keyboard,
              textAlign: TextAlign.end,
              style: AppText.body.copyWith(color: AppColors.secondary),
              decoration: const InputDecoration(border: InputBorder.none, isDense: true),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSizes.page, 8, AppSizes.page, 24),
          children: [
            if (!widget.firstLaunch) const BackLink('Plan'),
            LargeTitle(
              widget.firstLaunch ? 'Welcome to WeDriGo' : 'Settings',
              subtitle: widget.firstLaunch ? t('Tell us who you are. You can change this later.') : null,
            ),
            const SectionHeader('You'),
            InsetCard(children: [
              _field('Name', _name),
              _field('Your phone', _phone, keyboard: TextInputType.phone),
            ]),
            const SectionHeader('Your team'),
            InsetCard(children: [
              _field('Site manager', _managerName),
              _field('Manager phone', _supervisor, keyboard: TextInputType.phone),
              // Your own crew is led by you; name the leads of the others.
              for (final crew in crewNames)
                if (crew != _crew) _field(t('{crew} lead', {'crew': crew}), _leads[crew]!),
            ]),
            const SectionFooter('Shown on alerts, jobs and the Crews tab. Demo names are filled in; change them to your team.'),
            const SectionHeader('Crew'),
            SegmentedControl<String>(
              values: crewNames,
              label: (c) => c,
              selected: _crew,
              onChanged: (c) => setState(() => _crew = c),
            ),
            const SectionHeader('Time to get down'),
            SegmentedControl<int>(
              values: const [10, 20, 30],
              label: (m) => '$m min',
              selected: _descent,
              onChanged: (m) => setState(() => _descent = m),
            ),
            const SectionFooter(
              'Only sets when the climb-down alarm rings. It never changes a Go, Delay or No-Go decision.',
            ),
            if (!widget.firstLaunch) ...[
              const AppTimeSection(),
              const SectionHeader('Assistant'),
              InsetCard(children: [
                ListRow(
                  title: 'Offline assistant',
                  value: aiStatusText(context.watch<AppState>().ai),
                  chevron: true,
                  onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => const AssistantScreen())),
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
            ],
            const SizedBox(height: 24),
            PillButton(widget.firstLaunch ? 'Continue' : 'Save', onPressed: _save),
          ],
        ),
      ),
    );
  }
}
