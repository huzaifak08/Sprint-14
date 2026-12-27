import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// From this width the sidebar is always open; below it, it's a drawer.
const double webDesktopWidth = 1000;

/// The frame around every signed-in page: sidebar, top bar and [body].
class WebShell extends StatelessWidget {
  final WebAuth auth;
  final WebAccount account;
  final List<BusinessModel> businesses;
  final BusinessModel? business;
  final ValueChanged<BusinessModel> onBusiness;

  /// In the top bar on a desktop, above [body] on a phone.
  final Widget? periodPicker;

  /// Null hides the refresh button.
  final VoidCallback? onRefresh;
  final bool refreshing;
  final Widget body;

  const WebShell({
    super.key,
    required this.auth,
    required this.account,
    required this.businesses,
    required this.business,
    required this.onBusiness,
    required this.body,
    this.periodPicker,
    this.onRefresh,
    this.refreshing = false,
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
        Expanded(child: body),
      ],
    );
    return Scaffold(
      drawer: desktop
          ? null
          : const Drawer(width: 264, child: SafeArea(child: _Sidebar())),
      body: desktop
          ? Row(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(14, 14, 0, 14),
                  child: GlassBlur(
                    borderRadius: BorderRadius.all(Radius.circular(20)),
                    child: SizedBox(width: 224, child: _Sidebar()),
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
  const _Sidebar();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 6),
      child: Text(text, style: TextStyle(fontSize: 12, color: theme.hintColor)),
    );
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
          const _NavItem(
            icon: Icons.space_dashboard_rounded,
            label: 'Dashboard',
            selected: true,
          ),
          heading('Business'),
          const _NavItem(icon: Icons.receipt_long_rounded, label: 'Sales'),
          const _NavItem(icon: Icons.inventory_2_rounded, label: 'Products'),
          const _NavItem(icon: Icons.payments_rounded, label: 'Expenses'),
          const _NavItem(icon: Icons.group_rounded, label: 'Team'),
          heading('Personal'),
          const _NavItem(icon: Icons.menu_book_rounded, label: 'Ledger'),
          const _NavItem(icon: Icons.event_rounded, label: 'Events'),
          const _NavItem(icon: Icons.view_kanban_rounded, label: 'Projects'),
        ],
      ),
    );
  }
}

/// Pages that aren't built yet are listed as "Soon" and can't be opened.
class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  const _NavItem({
    required this.icon,
    required this.label,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      enabled: selected,
      selected: selected,
      selectedColor: theme.colorScheme.onSurface,
      selectedTileColor: Colors.white.withValues(alpha: 0.1),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      horizontalTitleGap: 12,
      minLeadingWidth: 20,
      leading: Icon(icon, size: 20),
      title: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      trailing: selected
          ? null
          : Text(
              'Soon',
              style: TextStyle(fontSize: 11, color: theme.hintColor),
            ),
      // Already here: on a phone, close the drawer.
      onTap: selected ? () => Scaffold.maybeOf(context)?.closeDrawer() : null,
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
              child: _BusinessSwitcher(shell: shell),
            ),
          ),
          if (desktop && picker != null) ...[
            const SizedBox(width: 16),
            picker,
            const SizedBox(width: 8),
          ],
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
                      tooltip: 'Refresh',
                      onPressed: shell.onRefresh,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
            ),
          _AccountMenu(auth: shell.auth, account: shell.account),
        ],
      ),
    );
  }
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

class _AccountMenu extends StatelessWidget {
  final WebAuth auth;
  final WebAccount account;
  const _AccountMenu({required this.auth, required this.account});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = account.name.trim();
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
          leadingIcon: const Icon(Icons.logout_rounded, size: 18),
          onPressed: auth.signOut,
          child: const Text('Sign out'),
        ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'Account',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: AppNetworkImage(
          path: null,
          size: 32,
          fallbackLetter: name.isEmpty ? 'U' : name.characters.first,
        ),
      ),
    );
  }
}
