import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../widgets/tab_bar.dart';
import 'active_task_screen.dart';
import 'my_jobs_screen.dart';
import 'plan_screen.dart';
import 'schedule_screen.dart';
import 'demo_panel.dart';
import 'plan_parts.dart' show PlanTopBar;
import 'settings_screen.dart' show SettingsScreen;
import 'setup_screen.dart';
import 'technicians_screen.dart';

/// Picks the first screen: setup on first launch, the active task
/// while one runs (also after a restart), otherwise the tabs for the role.
class RootScreen extends StatelessWidget {
  const RootScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (app.profile == null) return const SetupScreen();
    final finished = app.finished;
    if (finished != null) return TaskFinishedScreen(checkIn: finished);
    if (app.myActive != null) return const ActiveTaskScreen();
    return HomeTabs(key: ValueKey(app.role));
  }
}

/// Plan and My jobs (technician) or Plan, Schedule and Technicians (manager). The role
/// comes from setup; only the debug switch in [SettingsScreen] changes it. Each tab has
/// its own navigator, so screens opened inside it keep the tab bar.
class HomeTabs extends StatefulWidget {
  const HomeTabs({super.key});

  @override
  State<HomeTabs> createState() => _HomeTabsState();
}

class _HomeTabsState extends State<HomeTabs> {
  int _index = 0;
  final _navigators = [GlobalKey<NavigatorState>(), GlobalKey<NavigatorState>(), GlobalKey<NavigatorState>()];

  Widget _tab(int i, Widget screen) => Navigator(
        key: _navigators[i],
        onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => screen),
      );

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final manager = app.role == Role.manager;
    return NavigatorPopHandler(
      // The Android back button goes back inside the open tab first.
      onPop: () => _navigators[_index].currentState?.maybePop(),
      child: Scaffold(
        body: Column(
          children: [
            // The same top bar (you, the app name, the ⋮ menu) on every tab.
            PlanTopBar(
              onSettings: () => Navigator.of(context, rootNavigator: true)
                  .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
              onLongPress: () => showDemoPanel(context),
            ),
            Expanded(
              // The bar already keeps clear of the status bar.
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: IndexedStack(
                  index: _index,
                  children: [
                    _tab(0, const PlanScreen()),
                    if (manager) _tab(1, const ScheduleScreen()),
                    _tab(manager ? 2 : 1, manager ? const TechniciansScreen() : const MyJobsScreen()),
                  ],
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: AppTabBar(
          index: _index,
          onTap: (i) {
            if (i == _index) _navigators[i].currentState?.popUntil((r) => r.isFirst);
            setState(() => _index = i);
          },
          items: [
            const TabItem(Icons.calendar_today_outlined, Icons.calendar_today, 'Plan'),
            if (manager) const TabItem(Icons.view_week_outlined, Icons.view_week, 'Schedule'),
            manager
                ? TabItem(Icons.groups_outlined, Icons.groups, 'Technicians', badge: app.room.needAttention.length)
                : TabItem(Icons.work_outline, Icons.work, 'My jobs', badge: app.newJobCount),
          ],
        ),
      ),
    );
  }
}
