import 'package:digital_munshi/helpers/app_assets.dart';
import 'package:digital_munshi/services/savings_reminder_service.dart';
import 'dart:async';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:digital_munshi/cache/sync/pending_sync.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/svg.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:digital_munshi/clients/notifications/notification_cloud_service.dart';
import 'package:digital_munshi/providers/biometric_provider/biometric_provider.dart';
import 'package:digital_munshi/providers/notification_provider/notification_provider.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/services/biometric_service.dart';
import 'package:digital_munshi/views/add_or_update_ledger_view.dart';
import 'package:digital_munshi/views/business_views/business_view.dart';
import 'package:digital_munshi/providers/chat_provider/chat_provider.dart';
import 'package:digital_munshi/views/chat_views/chats_view.dart';
import 'package:digital_munshi/services/presence_service.dart';
import 'package:digital_munshi/views/event_ledgers_views/event_ledgers_view.dart';
import 'package:digital_munshi/views/ledger_view/ledger_view.dart';
import 'package:digital_munshi/views/notifications_view.dart';
import 'package:digital_munshi/views/projects_views/projects_view.dart';
import 'package:digital_munshi/views/settings_view.dart';

class HomeView extends ConsumerStatefulWidget {
  const HomeView({super.key});

  @override
  ConsumerState<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends ConsumerState<HomeView>
    with WidgetsBindingObserver {
  // A ValueNotifier instead of setState: changing tabs only rebuilds the
  // nav bar and the FAB, not the whole screen (app bar + all pages).
  final ValueNotifier<int> _selectedView = ValueNotifier<int>(0);
  late PageController _pageController;

  // True while a tap on the nav bar animates the PageView, so the pages it
  // passes through (Ledger -> Events -> Business) don't flash in the bar.
  bool _isAnimatingToPage = false;
  final NotificationCloudService _notificationService =
      NotificationCloudService();
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _selectedView.value);
    WidgetsBinding.instance.addObserver(this);
    _initLogic();
  }

  void _initLogic() {
    // ref.watch(appDataProvider).value;

    requestExactAlarmPermission();
    _notificationService.createDefaultChannel();
    _notificationService.requestNotificationPermission();
    _notificationService.handleForegroundNotifications(context);
    _notificationService.setUpInteractMessage(context);
    _notificationService.subscribeToAll();

    // Planner reminders live on the phone: rebuild them from saved entries
    // (covers reinstalls, updates and reboots).
    SavingsReminderService.instance.rescheduleAll();

    // Online dot in chats: on while the app is open.
    PresenceService.instance.goOnline();

    // Upload everything that was changed offline once we're back online.
    _connectivitySub = Connectivity().onConnectivityChanged.listen((result) {
      if (!mounted) return;
      if (result.any((r) => r != ConnectivityResult.none)) {
        syncAllPending(ref.read);
      }
    });
  }

  Future<void> _triggerAuthentication() async {
    final notifier = ref.read(securityProvider.notifier);

    // Only trigger if security is actually enabled in settings
    if (notifier.isSecurityEnabled) {
      final success = await BiometricService().authenticate();
      if (success) {
        notifier.setAuthenticated(true);
      }
    }
  }

  // Re-lock after the app has been in the background for a while.
  static const _relockAfter = Duration(seconds: 30);
  DateTime? _backgroundedAt;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _backgroundedAt = DateTime.now();
      PresenceService.instance.goOffline();
    } else if (state == AppLifecycleState.resumed) {
      PresenceService.instance.goOnline();
      final since = _backgroundedAt;
      _backgroundedAt = null;
      if (since != null && DateTime.now().difference(since) >= _relockAfter) {
        ref.read(securityProvider.notifier).lock();
      }
    }
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    _pageController.dispose();
    _selectedView.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<bool> requestExactAlarmPermission() async {
    if (Platform.isAndroid) {
      final status = await Permission.scheduleExactAlarm.request();
      return status.isGranted;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final appTheme = Theme.of(context);

    // 1. Watch the AsyncValue from the provider
    final securityState = ref.watch(securityProvider);

    // 2. Listen for state changes to auto-trigger the prompt
    ref.listen(securityProvider, (previous, next) {
      next.whenData((isAuthenticated) {
        if (!isAuthenticated) {
          _triggerAuthentication();
        }
      });
    });

    // 3. Handle the UI based on the AsyncValue states
    return securityState.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (err, stack) => _buildMainUI(appTheme), // Fallback if error
      data: (isAuthenticated) {
        if (!isAuthenticated) {
          return _buildLockScreen(appTheme);
        }
        return _buildMainUI(appTheme);
      },
    );
  }

  // --- UI Sections ---

  Widget _buildLockScreen(ThemeData appTheme) {
    return Scaffold(
      backgroundColor: appTheme.scaffoldBackgroundColor,
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              appTheme.colorScheme.primary.withValues(alpha: 0.05),
              appTheme.scaffoldBackgroundColor,
            ],
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Hero(
              tag: 'app_logo',
              child: SvgPicture.asset(AppAssets.logo, width: 100),
            ),
            const SizedBox(height: 40),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: appTheme.colorScheme.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.fingerprint_rounded,
                size: 60,
                color: appTheme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              "$appName is locked",
              style: appTheme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              "Please authenticate to access your data",
              style: appTheme.textTheme.bodyMedium?.copyWith(
                color: appTheme.textTheme.bodyMedium?.color?.withValues(
                  alpha: 0.6,
                ),
              ),
            ),
            const SizedBox(height: 60),
            ElevatedButton.icon(
              onPressed: _triggerAuthentication,
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text("UNLOCK APP"),
              style: ElevatedButton.styleFrom(
                backgroundColor: appTheme.colorScheme.primary,
                foregroundColor: appTheme.colorScheme.onPrimary,
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 16,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMainUI(ThemeData appTheme) {
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        title: const Text(appName),
        titleSpacing: 10,
        leading: Padding(
          padding: const EdgeInsets.only(left: 10),
          child: SvgPicture.asset(AppAssets.logo),
        ),
        actions: [
          if (ref.watch(isAppOwnerProvider))
            IconButton(
              tooltip: "Projects",
              icon: const Icon(Icons.rocket_launch_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const ProjectsView()),
              ),
            ),
          _buildNotificationButton(),
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const SettingsView()),
            ),
          ),
        ],
      ),
      body: PageView(
        controller: _pageController,
        onPageChanged: (index) {
          if (!_isAnimatingToPage) _selectedView.value = index;
        },
        // Kept alive so swiping back doesn't rebuild the whole page
        // (ledger table + chart) from scratch, which caused the stutter.
        children: const [
          _KeepAlivePage(child: LedgerView()),
          _KeepAlivePage(child: EventLedgersView()),
          _KeepAlivePage(child: BusinessView()),
          _KeepAlivePage(child: ChatsView()),
        ],
      ),
      bottomNavigationBar: _buildNavBar(appTheme),
      floatingActionButton: ValueListenableBuilder<int>(
        valueListenable: _selectedView,
        builder: (context, selected, _) {
          if (selected != 0) return const SizedBox.shrink();
          return FloatingActionButton(
            heroTag: 'home_add_ledger',
            backgroundColor: appTheme.colorScheme.primary,
            child: Icon(Icons.add, color: appTheme.colorScheme.onPrimary),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => const AddOrUpdateLedgerView(),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildNavBar(ThemeData appTheme) {
    final unreadChats = ref.watch(chatUnreadCountProvider);
    return ValueListenableBuilder<int>(
      valueListenable: _selectedView,
      builder: (context, selected, _) => GlassBlur(
        borderRadius: BorderRadius.zero,
        tint: const Color(0xC716161C),
        child: NavigationBar(
          selectedIndex: selected,
          onDestinationSelected: _goToPage,
          backgroundColor: isGlass(appTheme) ? Colors.transparent : null,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          height: 68,
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.account_balance_wallet_outlined),
              selectedIcon: Icon(Icons.account_balance_wallet_rounded),
              label: "Ledger",
            ),
            const NavigationDestination(
              icon: Icon(Icons.event_outlined),
              selectedIcon: Icon(Icons.event_rounded),
              label: "Events",
            ),
            const NavigationDestination(
              icon: Icon(Icons.storefront_outlined),
              selectedIcon: Icon(Icons.storefront_rounded),
              label: "Business",
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: unreadChats > 0,
                label: Text(unreadChats > 99 ? '99+' : '$unreadChats'),
                child: const Icon(Icons.chat_bubble_outline_rounded),
              ),
              selectedIcon: Badge(
                isLabelVisible: unreadChats > 0,
                label: Text(unreadChats > 99 ? '99+' : '$unreadChats'),
                child: const Icon(Icons.chat_bubble_rounded),
              ),
              label: "Chats",
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _goToPage(int index) async {
    _selectedView.value = index;
    _isAnimatingToPage = true;
    try {
      await _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } finally {
      _isAnimatingToPage = false;
    }
  }

  Widget _buildNotificationButton() {
    final unreadCount = ref.watch(notificationUnreadCountProvider);
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          // Premium Action Icon Button Base
          CircleAvatar(
            radius: 22,
            backgroundColor: const Color(
              0xFF4285F4,
            ).withValues(alpha: 0.1), // Subtle tint background
            child: IconButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const NotificationsView(),
                ),
              ),
              icon: const Icon(
                Icons.notifications_rounded,
                color: Color(0xFF4285F4),
              ),
            ),
          ),

          // 🔥 THE ATTRACIVE BADGE LAYER
          if (unreadCount > 0) // Only render if there are actually unread items
            Positioned(
              top: 2,
              right: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                constraints: const BoxConstraints(
                  minWidth: 18,
                  minHeight: 18, // Ensures a perfect circle for single digits
                ),
                decoration: BoxDecoration(
                  color: Colors.redAccent, // Vibrant accent red
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: theme
                        .scaffoldBackgroundColor, // Clean mask separation line
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.15),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Center(
                  child: Text(
                    unreadCount > 99 ? '99+' : unreadCount.toString(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Keeps a PageView child alive (and in its own repaint layer) while it is
/// off-screen, so switching tabs doesn't rebuild it.
class _KeepAlivePage extends StatefulWidget {
  final Widget child;
  const _KeepAlivePage({required this.child});

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return RepaintBoundary(child: widget.child);
  }
}
