# Signs a Store package with a new certificate that only this PC trusts, as
# Windows installs no unsigned ones. For tests: the Store signs the real one.
param([Parameter(Mandatory)][string]$Package)
$ErrorActionPreference = 'Stop'
[xml]$manifest = Get-Content store\AppxManifest.xml
$certificate = New-SelfSignedCertificate -Type CodeSigningCert -Subject $manifest.Package.Identity.Publisher -CertStoreLocation Cert:\CurrentUser\My
$file = "$env:TEMP\test.cer"
Export-Certificate -Cert $certificate -FilePath $file | Out-Null
Import-Certificate -FilePath $file -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
$signtool = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin\10.*\x64\signtool.exe' | Select-Object -Last 1
& $signtool sign /fd SHA256 /sha1 $certificate.Thumbprint $Package
if ($LASTEXITCODE) { throw 'Not signed' }
