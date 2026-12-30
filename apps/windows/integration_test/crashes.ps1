# On GitHub's Windows machines: keeps a report of every crash of the app
# (-Keep), and later says where in the code it crashed.
param([switch]$Keep)

if ($Keep) {
  $key = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting\LocalDumps\digital_munshi.exe'
  New-Item -Force $key | Out-Null
  New-ItemProperty $key DumpFolder -Value 'C:\crashes' | Out-Null
  New-ItemProperty $key DumpType -Value 2 -PropertyType DWord | Out-Null
  exit 0
}

Start-Sleep 10
Get-ChildItem C:\crashes -ErrorAction SilentlyContinue
Get-WinEvent -FilterHashtable @{LogName='Application'; ProviderName='Application Error','Windows Error Reporting'} -MaxEvents 5 -ErrorAction SilentlyContinue | Format-List TimeCreated, Message
foreach ($dump in Get-ChildItem C:\crashes -Filter *.dmp -ErrorAction SilentlyContinue) {
  & "${env:ProgramFiles(x86)}\Windows Kits\10\Debuggers\x64\cdb.exe" -z $dump.FullName -y build\windows\x64\runner\Debug -lines -c '.ecxr; kn 40; ~*kn 25; q'
}
exit 0
