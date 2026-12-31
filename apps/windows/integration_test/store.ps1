# Checks what is different in the Microsoft Store version: on a clean PC, as
# Microsoft's testers have, and on one that already has the installer's version.
param([Parameter(Mandatory)][string]$Setup, [Parameter(Mandatory)][string]$Package)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\picture.ps1"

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
function Find-Data($folder) {
  (Get-ChildItem $folder -Recurse -Filter digital_munshi.db -ErrorAction Ignore).FullName
}
function Install-Store {
  Add-AppxPackage $Package
  $script:store = Get-AppxPackage *DigitalMunshi*
  $script:id = "$($store.PackageFamilyName)!App"
  $script:folder = "$env:LOCALAPPDATA\Packages\$($store.PackageFamilyName)"
  Start-Process "shell:AppsFolder\$id"
  Until 'opens from the Start menu' { (App).MainWindowHandle }
  Start-Sleep 15
  if ((App).Path -notlike "$($store.InstallLocation)\*") { throw "Another copy is open: $((App).Path)" }
}

& "$PSScriptRoot\sign.ps1" $Package

'--- A clean PC'
Install-Store
$store | Format-List Name, Version, PackageFamilyName, InstallLocation
Save-Picture 'store'
$open = Get-NetTCPConnection -State Listen -OwningProcess (App).Id -ErrorAction Ignore |
  Where-Object LocalAddress -notin '127.0.0.1', '::1'
if ($open) { throw "Waits for connections: $($open | Out-String)" }
if (-not (Find-Data $folder)) { throw 'Its data is not in its own folder' }
"OK saves in $(Find-Data $folder)"
[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
$allowed = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($id).Setting
if ($allowed -ne 'Enabled') { throw "Reminders are $allowed" }

# What Windows does when someone clicks a reminder while the app is closed.
$path = (App).Path
Close-App
$click = Start-Job { [Activator]::CreateInstance([Type]::GetTypeFromCLSID('3f1b8a62-94de-4c0f-8a77-5e20b9d6c413')) }
Until 'a click on a reminder opens it' { (App).MainWindowHandle }
if ((App).Path -ne $path) { throw "Opened another copy: $((App).Path)" }
[void](Wait-Job $click -Timeout 30)
if ($click.State -ne 'Completed') { throw "The click: $($click.State) $($click.ChildJobs[0].Error)" }
Close-App
Remove-AppxPackage $store.PackageFullName
if (Get-AppxPackage *DigitalMunshi*) { throw 'Still installed' }
if (Test-Path $folder) { throw 'Its data is still there' }
'OK nothing is left after uninstalling'

"--- A PC with the installer's version"
(Start-Process -PassThru $Setup '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART').WaitForExit()
Until 'the installer opens the app' { (App).MainWindowHandle }
Start-Sleep 15
Close-App
$data = Find-Data $env:APPDATA
Install-Store
# So people stay signed in and keep their chats when they move to the Store.
$shared = $false
try { [IO.File]::Open($data, 'Open', 'Read', 'None').Dispose() } catch { $shared = $true }
if (-not $shared) { throw "It does not use $data. Its own: $(Find-Data $folder)" }
"OK goes on with the data in $data"

$first = (App).Id
$other = Start-Process -PassThru "$env:LOCALAPPDATA\Programs\Digital Munshi\digital_munshi.exe"
if (-not $other.WaitForExit(20000)) { throw 'Both copies are open' }
if ((App).Id -ne $first) { throw 'Not the same app' }
'OK only one copy at a time'
Close-App
Remove-AppxPackage $store.PackageFullName
if (-not (Test-Path $data)) { throw "Uninstalling removed the installer version's data" }
"OK uninstalling leaves the installer version's data alone"
