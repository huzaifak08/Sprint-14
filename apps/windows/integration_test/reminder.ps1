# Windows shows a scheduled reminder of the installed app, also the very first
# one: it silently drops those of apps it doesn't know, and knows this one by
# its shortcut in the Start menu.
$ErrorActionPreference = 'Stop'
$app = 'DigitalMunshi.Windows'
$null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
$null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml('<toast><visual><binding template="ToastGeneric"><text>Coming up: Rent</text></binding></visual></toast>')
$at = [DateTimeOffset]::Now.AddSeconds(5)
$toast = [Windows.UI.Notifications.ScheduledToastNotification]::new($xml, $at)
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($app).AddToSchedule($toast)
Start-Sleep 12
$shown = @([Windows.UI.Notifications.ToastNotificationManager]::History.GetHistory($app)).Count
if ($shown -ne 1) {
  Get-WinEvent -MaxEvents 20 'Microsoft-Windows-PushNotification-Platform/Operational' |
    Where-Object Id -in 2413, 2416, 2417, 3153 | ForEach-Object { "$($_.TimeCreated) $($_.Message)" }
  throw "Shown: $shown"
}
[Windows.UI.Notifications.ToastNotificationManager]::History.Clear($app)
'OK the first reminder is shown'
