# Runs the Windows App Certification Kit, the automatic part of what Microsoft
# checks when a version is sent to the Store. The package must be signed.
param([Parameter(Mandatory)][string]$Package)
$ErrorActionPreference = 'Stop'
$kit = "${env:ProgramFiles(x86)}\Windows Kits\10\App Certification Kit\appcert.exe"
$report = "$pwd\build\certification.xml"
& $kit reset | Out-Null
& $kit test -appxpackagepath (Resolve-Path $Package).Path -reportoutputpath $report | Select-Object -Last 5
[xml]$found = Get-Content $report
"Overall: $($found.REPORT.OVERALL_RESULT)"
$failed = @()
foreach ($test in $found.SelectNodes('//TEST')) {
  $result = $test.RESULT.InnerText
  "$result  $($test.NAME)$(if ($test.OPTIONAL -eq 'TRUE') { ' (optional)' })"
  if ($result -eq 'PASS') { continue }
  $test.MESSAGES.MESSAGE | Select-Object -First 8 | ForEach-Object { "    $($_.TEXT)" }
  if ($result -eq 'FAIL' -and $test.OPTIONAL -ne 'TRUE') { $failed += $test.NAME }
}
if ($failed) { throw "Microsoft would refuse it: $($failed -join ', ')" }
