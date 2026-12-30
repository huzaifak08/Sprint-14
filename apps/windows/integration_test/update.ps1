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
$log = "$pwd\build\update-site.log"
$server = Start-Process -PassThru -RedirectStandardError $log python "-m http.server 8123 --bind 127.0.0.1 --directory `"$site`""

try {
  # The app looks as soon as it opens, so the server must answer by then.
  # (-MaximumRetryCount doesn't retry when nothing answers at all.)
  $answer = $null
  for ($i = 0; -not $answer; $i++) {
    try { $answer = Invoke-RestMethod http://localhost:8123/update.json }
    catch { if ($i -ge 60) { throw }; Start-Sleep 1 }
  }
  if ($answer.version -ne $Version) { throw "The server offers $($answer.version)" }
  Copy-Item build\old-app.so $code
  $old = Start-Process -PassThru "$folder\digital_munshi.exe"
  Start-Sleep 20
  Save-Picture 'asks'
  # Nothing may wait for connections from outside, or Windows Firewall would
  # ask for permission.
  $open = Get-NetTCPConnection -State Listen -OwningProcess $old.Id -ErrorAction SilentlyContinue |
    Where-Object LocalAddress -notin '127.0.0.1', '::1'
  if ($open) { throw "Waits for connections: $($open | Out-String)" }

  # "Update now", seen from the middle of the screen (see the picture "asks").
  Add-Type -Name Mouse -Namespace Win32 -MemberDefinition '[DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);'
  $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  [System.Windows.Forms.Cursor]::Position = New-Object System.Drawing.Point `
    ([int]($screen.Width / 2 + 128)), ([int]($screen.Height / 2 + 54))
  Start-Sleep 1
  [Win32.Mouse]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero) # down
  Start-Sleep -Milliseconds 100
  [Win32.Mouse]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero) # up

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
  'What the app asked for, after this test itself:'
  Get-Content $log
}
