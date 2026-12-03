import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'state/app_state.dart';
import 'ui/screens/root_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WeDriGoApp());
}

/// Loads the settings, then shows the app.
class WeDriGoApp extends StatefulWidget {
  const WeDriGoApp({super.key});

  @override
  State<WeDriGoApp> createState() => _WeDriGoAppState();
}

class _WeDriGoAppState extends State<WeDriGoApp> {
  final Future<AppState> _loading = AppState.load();
  AppState? _state;

  @override
  void dispose() {
    _state?.dispose(); // stops the app's timer
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<AppState>(
        future: _loading,
        builder: (context, snapshot) {
          final state = _state = snapshot.data;
          if (state == null) {
            return MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(),
              home: Scaffold(
                body: Center(
                  child: snapshot.hasError
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('Could not load the rule files: ${snapshot.error}', style: AppText.body),
                        )
                      : const CircularProgressIndicator(),
                ),
              ),
            );
          }
          return ChangeNotifierProvider.value(
            value: state,
            child: MaterialApp(
              title: 'WeDriGo',
              debugShowCheckedModeBanner: false,
              theme: buildTheme(),
              home: const RootScreen(),
            ),
          );
        },
      );
}
