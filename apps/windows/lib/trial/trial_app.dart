import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi_windows/trial/trial_home_page.dart';
import 'package:digital_munshi_windows/trial/trial_sign_in_page.dart';

/// Step 1 of the Windows plan: a small app that shows whether signing in,
/// reading, saving and working offline are reliable on Windows. The real
/// screens replace this folder.
class TrialApp extends StatelessWidget {
  /// Why the app couldn't start; null when it did.
  final String? startProblem;
  const TrialApp({super.key, this.startProblem});

  @override
  Widget build(BuildContext context) {
    final problem = startProblem;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: AppData.shared.navigatorKey,
      title: appName,
      theme: glassTheme,
      builder: (context, child) => GlassBackground(child: child!),
      home: problem == null ? const _Session() : _StartFailed(problem),
    );
  }
}

class _Session extends ConsumerWidget {
  const _Session();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).value;
    return user == null
        ? const TrialSignInPage()
        : TrialHomePage(key: ValueKey(user.uid));
  }
}

class _StartFailed extends StatelessWidget {
  final String problem;
  const _StartFailed(this.problem);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: SelectableText(
          "$appName couldn't start. Please send a picture of this.\n\n$problem",
          textAlign: TextAlign.center,
        ),
      ),
    ),
  );
}
