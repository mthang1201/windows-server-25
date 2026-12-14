$ErrorActionPreference = 'Stop'

# Packer scans and installs explicitly, avoiding background update races.
$autoUpdate = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
New-Item $autoUpdate -Force | Out-Null
New-ItemProperty $autoUpdate -Name NoAutoUpdate -PropertyType DWord -Value 1 -Force | Out-Null

Set-Service WinRM -StartupType Automatic
Start-Service WinRM
$cert = New-SelfSignedCertificate -DnsName 'packer-build' -CertStoreLocation Cert:\LocalMachine\My
$cert.FriendlyName = 'Temporary Packer WinRM'
New-Item WSMan:\localhost\Listener -Transport HTTPS -Address '*' -CertificateThumbprint $cert.Thumbprint -Force |
    Out-Null
New-NetFirewallRule -Name PackerWinRM -DisplayName 'Temporary Packer WinRM' `
    -Direction Inbound -Protocol TCP -LocalPort 5986 -Action Allow | Out-Null
