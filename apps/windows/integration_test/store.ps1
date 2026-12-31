# Installs the Microsoft Store version next to the installer's one, as on a PC
# that moves from one to the other, and checks what is different in it.
param([Parameter(Mandatory)][string]$Setup, [Parameter(Mandatory)][string]$Package)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\picture.ps1"
New-Item -ItemType Directory -Force build | Out-Null

function Until($what, [scriptblock]$ready) {
  for ($i = 0; $i -lt 60; $i++) {
    if (& $ready) { "OK $what"; return }
    Start-Sleep 1
  }
  Save-Picture 'stuck'
  throw "Never happened: $what"
}
function App { Get-Process digital_munshi -ErrorAction Ignore }
function Close-App {
  Stop-Process -Name digital_munshi
  Until 'is closed' { -not (App) }
}

# The installer's version, with something saved.
(Start-Process -PassThru $Setup '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART').WaitForExit()
Until 'the installer opens the app' { (App).MainWindowHandle }
Start-Sleep 15
Close-App
$saved = Get-ChildItem $env:APPDATA -Recurse -Filter digital_munshi.db | Select-Object -First 1
"The installer's version saves in $($saved.FullName)"
python -c "import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute('CREATE TABLE from_installer (a)'); c.commit()" $saved.FullName
if ($LASTEXITCODE) { throw 'No mark in its data' }

& "$PSScriptRoot\sign.ps1" $Package
Add-AppxPackage $Package
$store = Get-AppxPackage *DigitalMunshi*
$store | Format-List Name, Version, PackageFamilyName, InstallLocation
$id = "$($store.PackageFamilyName)!App"

Start-Process "shell:AppsFolder\$id"
Until 'opens from the Start menu' { (App).MainWindowHandle }
Start-Sleep 15
Save-Picture 'store'
$path = (App).Path
if ($path -notlike "$($store.InstallLocation)\*") { throw "Another copy is open: $path" }
$open = Get-NetTCPConnection -State Listen -OwningProcess (App).Id -ErrorAction Ignore |
  Where-Object LocalAddress -notin '127.0.0.1', '::1'
if ($open) { throw "Waits for connections: $($open | Out-String)" }

# Which data it sees.
$own = Get-ChildItem "$env:LOCALAPPDATA\Packages\$($store.PackageFamilyName)" -Recurse -Filter digital_munshi.db
"It saves in $($own.FullName)"
python -c "import sqlite3, sys; print('DATA from the installer version:', sqlite3.connect(sys.argv[1]).execute('SELECT name FROM sqlite_master WHERE name = ?', ('from_installer',)).fetchall())" "$($own.FullName)"

# The installer's copy must not open next to it.
$first = (App).Id
$other = Start-Process -PassThru "$env:LOCALAPPDATA\Programs\Digital Munshi\digital_munshi.exe"
if (-not $other.WaitForExit(20000)) { throw 'Both copies are open' }
if ((App).Id -ne $first) { throw 'Not the same app' }
'OK only one copy at a time'

[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
"Notifications: $([Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($id).Setting)"

# What Windows does when someone clicks a reminder while the app is closed.
Close-App
$click = Start-Job { [Activator]::CreateInstance([Type]::GetTypeFromCLSID('3f1b8a62-94de-4c0f-8a77-5e20b9d6c413')) }
Until 'a click on a reminder opens it' { (App).MainWindowHandle }
if ((App).Path -ne $path) { throw "Opened another copy: $((App).Path)" }
Start-Sleep 5
"The click: $($click.State) $($click.ChildJobs[0].Error)"
Close-App

Remove-AppxPackage $store.PackageFullName
if (Get-AppxPackage *DigitalMunshi*) { throw 'Still installed' }
'OK is gone after uninstalling'
