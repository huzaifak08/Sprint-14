import 'package:flutter/material.dart';
import 'package:digital_munshi/web/browser/browser.dart';

/// The Windows app's page in the Microsoft Store.
const windowsAppPage = 'https://apps.microsoft.com/detail/9NZXJJRMGW5V';

/// Opens the Windows app's page. Only an icon when there's no room for words.
class WindowsDownloadButton extends StatelessWidget {
  final bool small;
  const WindowsDownloadButton({super.key, this.small = false});

  @override
  Widget build(BuildContext context) {
    void open() => openInNewTab(windowsAppPage);
    const label = 'Download for Windows';
    const icon = Icon(Icons.desktop_windows_outlined, size: 18);
    if (small) {
      return IconButton(tooltip: label, onPressed: open, icon: icon);
    }
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        shape: const StadiumBorder(),
      ),
      onPressed: open,
      icon: icon,
      label: const Text(label),
    );
  }
}
