$ErrorActionPreference = 'Stop'

$os = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
if ($os.CurrentBuild -ne '26100' -or $os.EditionID -ne 'ServerStandard' -or $os.InstallationType -ne 'Server') {
    throw "Expected Windows Server 2025 Standard Desktop Experience. Found $($os.CurrentBuild), $($os.EditionID), $($os.InstallationType)."
}
if ($env:CHECK_PHASE -eq 'edition') { return }

if ([int]$os.UBR -lt 34034) {
    throw "Windows build 26100.$($os.UBR) is below the December 2026 baseline 26100.34034 (KB5143580)."
}

$updateSystem = New-Object -ComObject Microsoft.Update.SystemInfo
$cbsReboot = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
if ($updateSystem.RebootRequired -or (Test-Path $cbsReboot)) {
    throw 'Windows is still waiting for a servicing reboot.'
}

$session = New-Object -ComObject Microsoft.Update.Session
$searcher = $session.CreateUpdateSearcher()
$remaining = $searcher.Search($env:UPDATE_SEARCH)
if ($remaining.ResultCode -ne 2) { throw "Windows Update scan returned $($remaining.ResultCode)." }
$pending = @($remaining.Updates | Where-Object { $_.Title -notlike '*Preview*' })
if ($pending.Count -gt 0) {
    throw "Applicable updates remain: $($pending.Title -join '; ')"
}

$hotfixes = @(Get-HotFix | Select-Object -ExpandProperty HotFixID)
$dotnetKbs = @('KB5137282')
if ($env:DOTNET_SUPERSEDING_KB) { $dotnetKbs += $env:DOTNET_SUPERSEDING_KB }
$dotnetPatch = $dotnetKbs | Where-Object { $_ -in $hotfixes } | Select-Object -First 1
if (-not $dotnetPatch) {
    $installed = $searcher.Search("IsInstalled=1 and Type='Software'")
    if ($installed.ResultCode -ne 2) { throw "Installed update scan returned $($installed.ResultCode)." }
    foreach ($kb in $dotnetKbs) {
        if ($installed.Updates | Where-Object { $kb.Substring(2) -in $_.KBArticleIDs } | Select-Object -First 1) {
            $dotnetPatch = $kb
            break
        }
    }
}
if (-not $dotnetPatch) { throw "No installed .NET Framework baseline found ($($dotnetKbs -join ', '))." }

$admin = Get-LocalUser | Where-Object { $_.SID.Value -match '-500$' }
$report = [ordered]@{
    edition = $os.EditionID
    installation_type = 'Desktop Experience'
    windows_build = "$($os.CurrentBuild).$($os.UBR)"
    dotnet_kb = $dotnetPatch
    dotnet_35_enabled = [bool](Get-WindowsFeature NET-Framework-Core).Installed
    installed_hotfixes = @($hotfixes | Sort-Object)
    pending_updates = $pending.Count
    reboot_required = $false
    pre_sysprep_machine_sid = $admin.SID.AccountDomainSid.Value
    checked_utc = (Get-Date).ToUniversalTime().ToString('o')
}
$report | ConvertTo-Json | Set-Content C:\Windows\Temp\packer-patch-report.json -Encoding ASCII
