import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/rules.dart';
import '../../state/app_state.dart';
import '../widgets/tab_bar.dart';
import 'active_task_screen.dart';
import 'assistant_chat_screen.dart';
import 'crews_screen.dart';
import 'my_jobs_screen.dart';
import 'plan_screen.dart';
import 'profile_screen.dart';

/// Picks the first screen: profile setup on first launch, the active task
/// while one runs (also after a restart), otherwise the tabs for the role.
class RootScreen extends StatelessWidget {
  const RootScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (app.profile == null) return const ProfileScreen(firstLaunch: true);
    final finished = app.finished;
    if (finished != null) return TaskFinishedScreen(checkIn: finished);
    if (app.myActive != null) return const ActiveTaskScreen();
    return HomeTabs(key: ValueKey(app.role));
  }
}

/// Plan and My jobs (technician) or Plan and Crews (manager). Each tab has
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
        body: IndexedStack(
          index: _index,
          children: [
            _tab(0, const PlanScreen()),
            _tab(1, manager ? const CrewsScreen() : const MyJobsScreen()),
            _tab(2, const AssistantChatScreen()),
          ],
        ),
        bottomNavigationBar: AppTabBar(
          index: _index,
          onTap: (i) {
            if (i == _index) _navigators[i].currentState?.popUntil((r) => r.isFirst);
            setState(() => _index = i);
          },
          items: [
            const TabItem(Icons.calendar_today_outlined, 'Plan'),
            manager
                ? TabItem(Icons.groups_outlined, 'Crews', badge: app.room.needAttention.length)
                : TabItem(Icons.work_outline, 'My jobs', badge: app.newJobCount),
            const TabItem(Icons.auto_awesome_outlined, 'Assistant'),
          ],
        ),
      ),
    );
  }
}
