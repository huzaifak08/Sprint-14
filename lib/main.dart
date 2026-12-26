import 'dart:io';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:workmanager/workmanager.dart';
import 'package:digital_munshi/cache/cache_owner.dart';
import 'package:digital_munshi/cache/init_cache.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/helpers/theme.dart';
import 'package:digital_munshi/providers/app_provider_container.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/settings_provider/settings_provider.dart';
import 'package:digital_munshi/services/chat_backup/backup_task.dart';
import 'package:digital_munshi/services/chat_delivery.dart';
import 'package:digital_munshi/services/chat_notifications.dart';
import 'package:digital_munshi/services/calls/call_pushes.dart';
import 'package:digital_munshi/services/project_notifications.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/services/routes_service.dart';
import 'package:digital_munshi/views/call_views/call_host.dart';
import 'package:digital_munshi/views/auth/sign_in_view.dart';

@pragma('vm:entry-point')
Future<void> _firebaseBackgroundHandler(RemoteMessage message) async {
  // The app is running (in the background): it handles the push. Starting
  // Firebase here as well would shut down the app's own.
  if (await ChatNotifications.pushToApp(message.data)) return;
  await Firebase.initializeApp();
  await _handleBackgroundPush(message.data);
}

/// A push that came while the app wasn't in front.
Future<void> _handleBackgroundPush(Map<String, dynamic> data) async {
  // A call with the app closed rings as the call notification.
  if (await CallPushes.handleInBackground(data)) return;
  // Project reminders: drawn by the app (the day-14 one has a button).
  if (await ProjectNotifications.showPush(data)) return;
  await markChatDelivered(data);
  // Android: a chat message's notification is drawn here (Reply, Mark as
  // read); the push itself carries only data.
  if (data['type'] == ChatPushType.message) {
    await ChatNotifications.showMessage(data);
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Cache:
  await LocalCacheManager.initDatabase();

  await Firebase.initializeApp();

  // Make sure the local cache belongs to the signed-in account (if any)
  // before any provider reads it.
  final existingUser = FirebaseAuth.instance.currentUser;
  if (existingUser != null) await CacheOwner.ensureOwner(existingUser.uid);

  // Notifications:
  FirebaseMessaging.onBackgroundMessage(_firebaseBackgroundHandler);
  // Buttons and pushes from the background come here while the app runs.
  ChatNotifications.listenInApp(
    onPush: (data) async {
      // A call rings as its notification (and its screen is up once the
      // app is opened); everything else as before.
      if (await CallPushes.handle(data, inFront: false)) return;
      await _handleBackgroundPush(data);
    },
  );

  // Chat backups in the background (Android; iPhone backs up when opened).
  if (Platform.isAndroid) {
    try {
      await Workmanager().initialize(chatBackupDispatcher);
    } catch (_) {}
  }

  // "Mark as applied" on a project reminder goes through the app's
  // projects while it runs (cache, screen and upload together).
  ProjectNotifications.inApp = (projectId, stage) => AppProviderContainer
      .instance
      .read(projectProvider.notifier)
      .markReached(projectId, stage);

  // A single provider container for the whole app. Non-widget code
  // (e.g. background handlers) reads the same instance.
  runApp(
    UncontrolledProviderScope(
      container: AppProviderContainer.instance,
      child: const MyApp(),
    ),
  );
}

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Session ended outside the app (account disabled/deleted, token
    // revoked): go back to sign-in. Sign-outs and account deletion started
    // in the app navigate themselves, so they're skipped here.
    ref.listen(authControllerProvider, (previous, next) {
      if (ref.read(authControllerProvider.notifier).signingOut) return;
      final wasSignedIn = previous?.value != null;
      final nowSignedOut = !next.isLoading && next.value == null;
      if (wasSignedIn && nowSignedOut) {
        AppData.shared.navigatorKey.currentState?.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const SignInView()),
          (route) => false,
        );
      }
    });

    final settings = ref.watch(appSettingsProvider);
    return settings.when(
      data: (config) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: AppData.shared.navigatorKey,
          title: appName,
          theme: config.glass ? glassTheme : lightTheme,
          darkTheme: config.glass ? glassTheme : darkTheme,
          themeMode: config.themeMode,
          // The shared glass backdrop, and the call screen host (opens the
          // call screen over whatever is showing).
          builder: (context, child) {
            final app = CallHost(child: child!);
            return config.glass ? GlassBackground(child: app) : app;
          },
          initialRoute: RouteName.splashView,
          onGenerateRoute: Routes.generateRoute,
        );
      },
      loading: () => const MaterialApp(
        home: Scaffold(body: Center(child: CircularProgressIndicator())),
      ),
      error: (err, stack) => MaterialApp(
        home: Scaffold(body: Center(child: Text("Init Error: $err"))),
      ),
    );
  }
}

// dart run build_runner build --delete-conflicting-outputs
