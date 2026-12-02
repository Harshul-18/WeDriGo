import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/basics.dart';
import '../widgets/buttons.dart';
import '../widgets/segmented_control.dart';
import 'decision_log_screen.dart';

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
  late String _crew;
  late int _descent;

  @override
  void initState() {
    super.initState();
    final p = context.read<AppState>().profile ?? Profile.demo;
    _name = TextEditingController(text: p.name);
    _phone = TextEditingController(text: p.phone);
    _supervisor = TextEditingController(text: p.supervisorPhone);
    _crew = p.crew;
    _descent = p.descentMinutes;
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _supervisor.dispose();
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
      role: app.role,
    ));
    if (!mounted) return;
    if (widget.firstLaunch) return; // RootScreen switches to the app by itself.
    Navigator.of(context).pop();
    showToast(context, 'Profile saved');
  }

  Widget _field(String label, TextEditingController controller, {TextInputType? keyboard}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(children: [
          SizedBox(width: 120, child: Text(label, style: AppText.body)),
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
              subtitle: widget.firstLaunch ? 'Tell us who you are. You can change this later.' : null,
            ),
            const SectionHeader('You'),
            InsetCard(children: [
              ListRow(title: 'Role', value: context.watch<AppState>().role.label),
              _field('Name', _name),
              _field('Your phone', _phone, keyboard: TextInputType.phone),
              _field('Supervisor', _supervisor, keyboard: TextInputType.phone),
            ]),
            const SectionFooter('Your role comes with your account. Ask your administrator to change it.'),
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
