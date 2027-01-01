import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/storage/web_save_state.dart';
import 'package:digital_munshi/web/web_address.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_photo.dart';
import 'package:digital_munshi/web/web_section.dart';
import 'package:digital_munshi/web/widgets/web_side_panel.dart';
import 'package:digital_munshi/web/widgets/windows_download.dart';

/// From this width the sidebar is always open; below it, it's a drawer.
const double webDesktopWidth = 1000;

/// The frame around every signed-in page: sidebar, top bar and [body].
class WebShell extends StatelessWidget {
  final WebAuth auth;
  final WebAccount account;

  /// The open page, and the ones this person may open.
  final WebSection section;
  final List<WebSection> sections;
  final ValueChanged<WebSection> onSection;
  final List<BusinessModel> businesses;
  final BusinessModel? business;
  final ValueChanged<BusinessModel> onBusiness;
  final VoidCallback onNewBusiness;

  /// Null when the role doesn't allow it.
  final VoidCallback? onEditBusiness;
  final VoidCallback? onSettings;
  final VoidCallback? onActivity;

  /// What's typed in the search field; null hides it.
  final TextEditingController? search;
  final FocusNode? searchFocus;

  /// In the top bar on a desktop, above [body] on a phone.
  final Widget? periodPicker;

  /// Null hides the refresh button.
  final VoidCallback? onRefresh;
  final bool refreshing;

  /// Only in the Windows app.
  final Widget? updateButton;
  final Widget body;

  const WebShell({
    super.key,
    required this.auth,
    required this.account,
    required this.section,
    required this.sections,
    required this.onSection,
    required this.businesses,
    required this.business,
    required this.onBusiness,
    required this.onNewBusiness,
    this.onEditBusiness,
    this.onSettings,
    this.onActivity,
    this.search,
    this.searchFocus,
    required this.body,
    this.periodPicker,
    this.onRefresh,
    this.refreshing = false,
    this.updateButton,
  });

  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width >= webDesktopWidth;
    final page = Column(
      children: [
        _TopBar(shell: this, desktop: desktop),
        if (!desktop && periodPicker != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Center(child: periodPicker),
          ),
        if (!desktop && search != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: _Search(shell: this),
          ),
        Expanded(child: body),
      ],
    );
    return Scaffold(
      drawer: desktop
          ? null
          : Drawer(
              width: 264,
              child: SafeArea(child: _Sidebar(shell: this)),
            ),
      body: desktop
          ? Row(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 0, 14),
                  child: Material(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: const BorderRadius.all(Radius.circular(20)),
                    child: SizedBox(width: 224, child: _Sidebar(shell: this)),
                  ),
                ),
                Expanded(child: page),
              ],
            )
          : SafeArea(child: page),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final WebShell shell;
  const _Sidebar({required this.shell});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 6),
      child: Text(text, style: TextStyle(fontSize: 12, color: theme.hintColor)),
    );
    Iterable<Widget> items(bool Function(WebSection) which) => [
      for (final s in shell.sections)
        if (which(s))
          _NavItem(
            section: s,
            selected: s == shell.section,
            onTap: () {
              Scaffold.maybeOf(context)?.closeDrawer();
              shell.onSection(s);
            },
          ),
    ];
    final business = items((s) => s != WebSection.dashboard && !s.isPersonal);
    return Material(
      type: MaterialType.transparency,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
            child: Text(
              appName,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          ...items((s) => s == WebSection.dashboard),
          if (business.isNotEmpty) heading('Business'),
          ...business,
          heading('Personal'),
          ...items((s) => s.isPersonal),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final WebSection section;
  final bool selected;
  final VoidCallback onTap;
  const _NavItem({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      selected: selected,
      selectedColor: theme.colorScheme.onSurface,
      selectedTileColor: Colors.white.withValues(alpha: 0.1),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      horizontalTitleGap: 12,
      minLeadingWidth: 20,
      leading: Icon(section.icon, size: 20),
      title: Text(
        section.label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      trailing: section == WebSection.chats
          ? DesktopExtras.app?.unreadChats()
          : null,
      onTap: onTap,
    );
  }
}

class _TopBar extends StatelessWidget {
  final WebShell shell;
  final bool desktop;
  const _TopBar({required this.shell, required this.desktop});

  @override
  Widget build(BuildContext context) {
    final picker = shell.periodPicker;
    return Padding(
      padding: EdgeInsets.fromLTRB(desktop ? 24 : 8, 14, desktop ? 24 : 8, 0),
      child: Row(
        children: [
          if (!desktop)
            IconButton(
              tooltip: 'Menu',
              onPressed: () => Scaffold.of(context).openDrawer(),
              icon: const Icon(Icons.menu_rounded),
            ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: shell.section.isPersonal
                  ? _Title(shell.section.label)
                  : _BusinessSwitcher(shell: shell),
            ),
          ),
          if (desktop && shell.search != null) ...[
            const SizedBox(width: 16),
            SizedBox(width: 220, child: _Search(shell: shell)),
          ],
          if (desktop && picker != null) ...[
            const SizedBox(width: 16),
            picker,
            const SizedBox(width: 8),
          ],
          _SaveStatus(desktop: desktop),
          if (shell.onRefresh != null)
            SizedBox.square(
              dimension: 48,
              child: shell.refreshing
                  ? const Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      tooltip: DesktopExtras.withKey('Refresh', 'F5'),
                      onPressed: shell.onRefresh,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
            ),
          ?shell.updateButton,
          if (DesktopExtras.app == null) ...[
            const SizedBox(width: 4),
            WindowsDownloadButton(
              small: MediaQuery.sizeOf(context).width < 1280,
            ),
            const SizedBox(width: 4),
          ],
          _AccountMenu(
            auth: shell.auth,
            account: shell.account,
            onProfile: () => shell.onSection(WebSection.profile),
          ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  final String text;
  const _Title(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Text(
      text,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );
}

class _Search extends StatelessWidget {
  final WebShell shell;
  const _Search({required this.shell});

  @override
  Widget build(BuildContext context) {
    final controller = shell.search!;
    final what = shell.section == WebSection.dashboard
        ? 'Search'
        : 'Search ${shell.section.label.toLowerCase()}';
    return Tooltip(
      message: DesktopExtras.app == null ? '' : 'Ctrl+F',
      child: SizedBox(
        height: 42,
        child: TextField(
          controller: controller,
          focusNode: shell.searchFocus,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: what,
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: controller.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: controller.clear,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            filled: true,
            border: const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(14)),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether what was entered is in the cloud. On a phone, "saved" isn't shown.
class _SaveStatus extends ConsumerWidget {
  final bool desktop;
  const _SaveStatus({required this.desktop});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(webSaveStateProvider);
    final theme = Theme.of(context);
    // No room for words beside the search and the dates: icons only.
    final narrow = desktop && MediaQuery.sizeOf(context).width < 1200;
    return ValueListenableBuilder(
      valueListenable: state,
      builder: (context, status, _) {
        switch (status) {
          case SaveStatus.saved:
            if (!desktop) return const SizedBox.shrink();
            return const _StatusIcon.saved();
          case SaveStatus.saving:
            if (narrow) return const _StatusIcon.saving();
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                'Saving…',
                style: TextStyle(fontSize: 13, color: theme.hintColor),
              ),
            );
          case SaveStatus.notSaved:
            final message = state.keepsUnsaved
                ? 'Saved on this PC, and sent to the cloud once there is '
                      'internet. Click to try now.'
                : 'Some changes are not in the cloud yet. '
                      'Keep this page open; tap to try again.';
            const icon = Icon(Icons.cloud_off_rounded, size: 18);
            final color = Colors.amber.shade400;
            if (narrow) {
              return SizedBox(
                width: 40,
                child: IconButton(
                  tooltip: message,
                  color: color,
                  padding: EdgeInsets.zero,
                  onPressed: state.retry,
                  icon: icon,
                ),
              );
            }
            return Tooltip(
              message: message,
              child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: color),
                onPressed: state.retry,
                icon: icon,
                label: Text(state.keepsUnsaved ? 'On this PC' : 'Not saved'),
              ),
            );
        }
      },
    );
  }
}

/// As wide in every state, so the bar doesn't move.
class _StatusIcon extends StatelessWidget {
  final String message;
  final IconData icon;
  const _StatusIcon.saved()
    : message = 'All changes saved',
      icon = Icons.cloud_done_outlined;
  const _StatusIcon.saving()
    : message = 'Saving…',
      icon = Icons.cloud_upload_outlined;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: message,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Icon(icon, size: 20, color: Theme.of(context).hintColor),
    ),
  );
}

class _BusinessLogo extends StatelessWidget {
  final BusinessModel business;
  const _BusinessLogo(this.business);

  @override
  Widget build(BuildContext context) {
    final logo = business.logoPath;
    return AppNetworkImage(
      // Only uploaded logos: a path to a file on a phone means nothing here.
      path: logo != null && logo.startsWith('http') ? logo : null,
      size: 28,
      isCircle: false,
      borderRadius: 8,
      fallbackLetter: business.name.trim().isEmpty
          ? 'B'
          : business.name.trim().characters.first,
    );
  }
}

class _BusinessSwitcher extends StatelessWidget {
  final WebShell shell;
  const _BusinessSwitcher({required this.shell});

  @override
  Widget build(BuildContext context) {
    final business = shell.business;
    if (business == null) return const SizedBox(height: 48);
    MenuItemButton action(IconData icon, String label, VoidCallback onTap) =>
        MenuItemButton(
          leadingIcon: Icon(icon, size: 20),
          onPressed: onTap,
          child: Text(label),
        );
    return MenuAnchor(
      menuChildren: [
        for (final b in shell.businesses)
          MenuItemButton(
            leadingIcon: _BusinessLogo(b),
            trailingIcon: b.id == business.id
                ? const Icon(Icons.check_rounded, size: 18)
                : null,
            onPressed: () => shell.onBusiness(b),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: Text(b.name, overflow: TextOverflow.ellipsis),
            ),
          ),
        const Divider(height: 1),
        if (shell.onEditBusiness case final edit?)
          action(Icons.edit_outlined, 'Edit business', edit),
        if (shell.onSettings case final open?)
          action(Icons.settings_outlined, 'Business settings', open),
        if (shell.onActivity case final open?)
          action(Icons.history_rounded, 'Activity log', open),
        action(Icons.add_rounded, 'New business', shell.onNewBusiness),
      ],
      builder: (context, menu, _) => Tooltip(
        message: 'Switch business',
        child: TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          ),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _BusinessLogo(business),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  business.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Icon(Icons.unfold_more_rounded, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountMenu extends ConsumerWidget {
  final WebAuth auth;
  final WebAccount account;
  final VoidCallback onProfile;
  const _AccountMenu({
    required this.auth,
    required this.account,
    required this.onProfile,
  });

  /// Signing out empties the page's memory, so first waits for what isn't
  /// saved yet.
  Future<void> _signOut(BuildContext context, WebSaveState state) async {
    if (!await state.flush()) {
      if (!context.mounted) return;
      final leave = await confirmWeb(
        context,
        title: state.keepsUnsaved
            ? 'Some entries are only on this PC'
            : 'Some changes are not saved',
        text: state.keepsUnsaved
            ? "They couldn't be sent to the cloud. They stay on this PC until "
                  'you sign in here again. If someone else signs in first, '
                  'they are lost.'
            : "They couldn't be sent to the cloud. If you sign out now, they "
                  'are lost.',
        action: 'Sign out anyway',
      );
      if (!leave) return;
    }
    const WebAddress().show(); // the next account starts afresh
    await auth.signOut();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saveState = ref.watch(webSaveStateProvider);
    final theme = Theme.of(context);
    final user = ref.watch(currentUserProvider).value;
    final name = (user?.name ?? '').trim().isEmpty
        ? account.name.trim()
        : user!.name.trim();
    return MenuAnchor(
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(
                account.email,
                style: TextStyle(fontSize: 13, color: theme.hintColor),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        MenuItemButton(
          leadingIcon: const Icon(Icons.person_rounded, size: 18),
          onPressed: onProfile,
          child: const Text('My profile'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.logout_rounded, size: 18),
          onPressed: () => _signOut(context, saveState),
          child: const Text('Sign out'),
        ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'Account',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: AppNetworkImage(
          path: ref.watch(myPhotoProvider),
          size: 32,
          fallbackLetter: name.isEmpty ? 'U' : name.characters.first,
        ),
      ),
    );
  }
}
