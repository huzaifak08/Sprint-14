# Turns the installed app into an older version, presses "Update now" in it and
# checks that the version in build\ gets installed and opens by itself.
param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$folder = "$env:LOCALAPPDATA\Programs\Digital Munshi"
$code = "$folder\data\app.so"
$new = (Get-FileHash $code).Hash

function Save-Picture($name) {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $picture = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
  [System.Drawing.Graphics]::FromImage($picture).CopyFromScreen(0, 0, 0, 0, $picture.Size)
  $small = New-Object System.Drawing.Bitmap $picture, 1024, ([int](1024 * $screen.Height / $screen.Width))
  $small.Save("$pwd\build\$name.jpg", [System.Drawing.Imaging.ImageFormat]::Jpeg)
  "UPDATE $name " + [Convert]::ToBase64String([IO.File]::ReadAllBytes("$pwd\build\$name.jpg"))
}

# What the release on GitHub has.
$site = New-Item -ItemType Directory -Force build\update-site
Copy-Item build\digital-munshi-setup.exe "$site\digital-munshi-setup-$Version.exe"
$hash = (Get-FileHash build\digital-munshi-setup.exe).Hash.ToLower()
@{ version = $Version; sha256 = $hash } | ConvertTo-Json | Set-Content "$site\update.json"
$server = Start-Process -PassThru python "-m http.server 8123 --bind 127.0.0.1 --directory `"$site`""

try {
  Copy-Item build\old-app.so $code
  $old = Start-Process -PassThru "$folder\digital_munshi.exe"
  Start-Sleep 20
  Save-Picture 'asks'
  # Nothing may wait for connections from outside, or Windows Firewall would
  # ask for permission.
  $open = Get-NetTCPConnection -State Listen -OwningProcess $old.Id -ErrorAction SilentlyContinue |
    Where-Object LocalAddress -notin '127.0.0.1', '::1'
  if ($open) { throw "Waits for connections: $($open | Out-String)" }

  $keys = New-Object -ComObject WScript.Shell
  if (-not $keys.AppActivate($old.Id)) { throw 'The window did not come to the front' }
  Start-Sleep 1
  $keys.SendKeys('{TAB}')   # Later
  $keys.SendKeys('{TAB}')   # Update now
  Start-Sleep 1
  $keys.SendKeys('{ENTER}')

  if (-not $old.WaitForExit(60000)) { Save-Picture 'stuck'; throw 'The old version is still open' }
  "The old version closed with $($old.ExitCode)"
  if ($old.ExitCode) { throw 'It crashed while closing' }
  $deadline = (Get-Date).AddSeconds(90)
  while (-not (Get-Process digital_munshi -ErrorAction SilentlyContinue)) {
    if ((Get-Date) -gt $deadline) { Save-Picture 'stuck'; throw 'The new version did not open' }
    Start-Sleep 1
  }
  Start-Sleep 15
  Save-Picture 'updated'
  if ((Get-FileHash $code).Hash -ne $new) { throw 'The old version is still installed' }
  if (@(Get-Process digital_munshi).Count -ne 1) { throw 'It should be open once' }
  "Updated itself to $Version"
  Stop-Process -Name digital_munshi
} finally {
  Stop-Process $server
}
