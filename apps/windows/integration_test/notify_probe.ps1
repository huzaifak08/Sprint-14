# What Windows does with notifications: for the app's own, and one of
# PowerShell's to compare with.
$ErrorActionPreference = 'Continue'
Get-Service WpnService, WpnUserService* | ForEach-Object { "PROBE $($_.Name) $($_.Status)" }
$null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
$null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
$shell = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
foreach ($id in 'DigitalMunshi.Windows', $shell) {
  $n = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($id)
  "PROBE $id setting $($n.Setting)"
}
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml('<toast><visual><binding template="ToastGeneric"><text>From PowerShell</text></binding></visual></toast>')
$n.Show([Windows.UI.Notifications.ToastNotification]::new($xml))
Start-Sleep 3
foreach ($id in 'DigitalMunshi.Windows', $shell) {
  "PROBE $id shown $([Windows.UI.Notifications.ToastNotificationManager]::History.GetHistory($id).Count)"
}
Get-ItemProperty 'HKCU:\Software\Classes\AppUserModelId\DigitalMunshi.Windows' | Out-String -Width 300
Get-WinEvent -MaxEvents 60 'Microsoft-Windows-PushNotification-Platform/Operational' -ErrorAction SilentlyContinue |
  ForEach-Object { "PROBE event $($_.TimeCreated.ToString('HH:mm:ss')) $($_.Id) $($_.Message -replace '\s+', ' ')" }
