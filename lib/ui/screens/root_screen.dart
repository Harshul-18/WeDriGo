import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../main.dart' show appNavigatorKey;
import '../../state/app_state.dart';
import '../theme.dart';
import '../widgets/segmented_control.dart';
import '../widgets/tab_bar.dart';
import 'active_task_screen.dart';
import 'assistant_chat_screen.dart';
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
    // The running task belongs to the technician view. In developer mode the
    // manager view shows the tabs, where the technician is "On site now".
    if (app.role == Role.technician) {
      final finished = app.finished;
      if (finished != null) return TaskFinishedScreen(checkIn: finished);
      if (app.myActive != null) return const ActiveTaskScreen();
    }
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
  final _navigators = [
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
  ];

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
              onSettings: () => Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              ),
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
                    _tab(
                      manager ? 2 : 1,
                      manager
                          ? const TechniciansScreen()
                          : const MyJobsScreen(),
                    ),
                    // The AI chat with tool calling (lib/ai/agent.dart).
                    _tab(manager ? 3 : 2, const AssistantChatScreen()),
                  ],
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: AppTabBar(
          index: _index,
          onTap: (i) {
            if (i == _index)
              _navigators[i].currentState?.popUntil((r) => r.isFirst);
            setState(() => _index = i);
          },
          items: [
            TabItem(
              Icons.calendar_today_outlined,
              Icons.calendar_today,
              'Plan',
              // Requests from technicians wait on the manager's Plan tab.
              badge: manager ? app.myWeekRequests.length : 0,
            ),
            if (manager)
              const TabItem(
                Icons.view_week_outlined,
                Icons.view_week,
                'Schedule',
              ),
            manager
                ? TabItem(
                    Icons.groups_outlined,
                    Icons.groups,
                    'Technicians',
                    badge: app.room.needAttention.length,
                  )
                : TabItem(
                    Icons.work_outline,
                    Icons.work,
                    'My jobs',
                    badge: app.newJobCount,
                  ),
            const TabItem(Icons.auto_awesome_outlined, Icons.auto_awesome, 'Assistant'),
          ],
        ),
      ),
    );
  }
}

/// Puts [DeveloperRoleBar] above every screen while developer mode is on
/// (not during setup, before there is a role to switch).
class DeveloperFrame extends StatelessWidget {
  final Widget child;

  const DeveloperFrame({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final show = context.select<AppState, bool>(
      (a) => a.developerMode && a.profile != null,
    );
    if (!show) return child;
    return Material(
      color: AppColors.background,
      child: Column(
        children: [
          const DeveloperRoleBar(),
          Expanded(
            // The bar already keeps clear of the status bar.
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

/// Developer mode only: switches between the two roles' screens. Switching
/// closes any open screen and goes back to the tabs.
class DeveloperRoleBar extends StatelessWidget {
  const DeveloperRoleBar({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return Container(
      color: AppColors.tabBar,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSizes.page,
            6,
            AppSizes.page,
            6,
          ),
          child: Row(
            children: [
              const Text('Dev', style: AppText.footnote),
              const SizedBox(width: 10),
              Expanded(
                child: SegmentedControl<Role>(
                  key: const ValueKey('developer-role-bar'),
                  values: const [Role.manager, Role.technician],
                  label: (r) =>
                      r == Role.manager ? 'Site manager' : 'Technician',
                  selected: app.role,
                  onChanged: (r) async {
                    if (r == app.role) return;
                    appNavigatorKey.currentState?.popUntil(
                      (route) => route.isFirst,
                    );
                    await app.setRole(r);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
