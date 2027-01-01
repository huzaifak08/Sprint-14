import 'package:flutter/material.dart';
import 'package:digital_munshi/web/browser/browser.dart';
import 'package:digital_munshi/web/desktop_extras.dart';

/// The Windows app's page in the Microsoft Store.
const windowsAppPage = 'https://apps.microsoft.com/detail/9NZXJJRMGW5V';

/// Opens the Windows app's page. Not shown in the Windows app itself.
class WindowsDownloadButton extends StatelessWidget {
  const WindowsDownloadButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (DesktopExtras.app != null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: () => openInNewTab(windowsAppPage),
        icon: const Icon(Icons.desktop_windows_outlined, size: 18),
        label: const Text('Download for Windows'),
      ),
    );
  }
}
