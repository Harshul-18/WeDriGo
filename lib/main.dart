import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsBinding;
import 'package:provider/provider.dart';

import 'state/app_state.dart';
import 'ui/screens/root_screen.dart';
import 'ui/theme.dart';
import 'l10n/tr.dart';
import 'ai/assistant.dart' show AiLanguage;

/// The app's navigator, so the developer bar (above it) can go back to the
/// first screen when it switches role.
final appNavigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Flutter web draws on a canvas; without this, screen readers see nothing
  // until the user finds the hidden "enable accessibility" button.
  if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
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

  @override
  Widget build(BuildContext context) => FutureBuilder<AppState>(
        future: _loading,
        builder: (context, snapshot) {
          final state = snapshot.data;
          if (state == null) {
            return MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(),
              home: Scaffold(
                body: Center(
                  child: snapshot.hasError
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(trf('Could not load the rule files: {0}', [snapshot.error]), style: AppText.body),
                        )
                      : const CircularProgressIndicator(),
                ),
              ),
            );
          }
          return ChangeNotifierProvider.value(
            value: state,
            // A new language rebuilds every screen in it.
            child: Selector<AppState, AiLanguage>(
              selector: (_, a) => a.language,
              builder: (_, language, _) => MaterialApp(
              key: ValueKey(language),
              title: 'WeDriGo',
              debugShowCheckedModeBanner: false,
              theme: buildTheme(),
              navigatorKey: appNavigatorKey,
              // In developer mode the role bar sits above every screen.
              builder: (context, child) => DeveloperFrame(child: child!),
              home: const RootScreen(),
            ),
            ),
          );
        },
      );
}
