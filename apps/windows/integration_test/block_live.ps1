# On GitHub's Windows machines: Google's live servers can't be reached, so the
# tests only ever use the local ones, also when a setting for one is ignored, as
# Firebase does with Storage's on Windows.
$hosts = 'firebasestorage.googleapis.com', 'firestore.googleapis.com',
  'identitytoolkit.googleapis.com', 'securetoken.googleapis.com',
  'www.googleapis.com', 'sprint14-d3ab2.firebasestorage.app'
$lines = $hosts | ForEach-Object { "127.0.0.1 $_"; "::1 $_" }
Add-Content "$env:SystemRoot\System32\drivers\etc\hosts" ("`r`n" + ($lines -join "`r`n"))
Clear-DnsClientCache
foreach ($name in $hosts) {
  $found = [System.Net.Dns]::GetHostAddresses($name)
  if ($found | Where-Object { -not [System.Net.IPAddress]::IsLoopback($_) }) { throw "$name can still be reached" }
}
