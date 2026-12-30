# Puts a picture of the lower right of the screen in the log, for
# notifications: a test's own pictures only have the app. Opens Windows' list of
# them, because GitHub's PCs have "Do not disturb" on.
param([Parameter(Mandatory)][string]$Name)
Start-Process 'ms-actioncenter:'
Start-Sleep 4
$null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
[Windows.UI.Notifications.ToastNotificationManager]::History.GetHistory('DigitalMunshi.Windows') |
  ForEach-Object { "SHOWN $($_.Content.InnerText.Trim() -replace '\s+', ' ')" }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$picture = New-Object System.Drawing.Bitmap 600, 500
[System.Drawing.Graphics]::FromImage($picture).CopyFromScreen(
  $screen.Width - 600, $screen.Height - 500, 0, 0, $picture.Size)
$file = New-Object IO.MemoryStream
$picture.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
$text = [Convert]::ToBase64String($file.ToArray())
for ($i = 0; $i -lt $text.Length; $i += 4000) {
  "PAGE $Name " + $text.Substring($i, [Math]::Min(4000, $text.Length - $i))
}
