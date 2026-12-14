$ErrorActionPreference = 'Stop'

try {
    # Give the shutdown command time to return over WinRM.
    Start-Sleep -Seconds 10

    $admin = Get-LocalUser | Where-Object { $_.SID.Value -match '-500$' }
    $random = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($random) } finally { $rng.Dispose() }
    $password = 'Aa1!' + [Convert]::ToBase64String($random)
    Set-LocalUser -SID $admin.SID -Password (ConvertTo-SecureString $password -AsPlainText -Force)

    $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    Set-ItemProperty $winlogon AutoAdminLogon '0'
    Remove-ItemProperty $winlogon -Name DefaultPassword, AutoLogonCount -ErrorAction SilentlyContinue

    Get-ChildItem WSMan:\localhost\Listener | Where-Object { $_.Keys -contains 'Transport=HTTPS' } |
        Remove-Item -Recurse -Force
    Remove-NetFirewallRule -Name PackerWinRM
    Stop-Service WinRM -Force
    Set-Service WinRM -StartupType Manual
    Get-ChildItem Cert:\LocalMachine\My | Where-Object FriendlyName -EQ 'Temporary Packer WinRM' |
        ForEach-Object { Remove-Item -LiteralPath "Cert:\LocalMachine\My\$($_.Thumbprint)" -DeleteKey }

    $autoUpdate = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    Remove-ItemProperty $autoUpdate -Name NoAutoUpdate

    $answerFiles = @(
        'Panther\Unattend.xml', 'Panther\Autounattend.xml',
        'Panther\Unattend\Unattend.xml', 'Panther\Unattend\Autounattend.xml',
        'System32\Sysprep\Unattend.xml', 'System32\Sysprep\Autounattend.xml',
        'Temp\packer-patch-report.json'
    )
    foreach ($name in $answerFiles) {
        $file = Join-Path $env:windir $name
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
    }

    Unregister-ScheduledTask -TaskName PackerFinalize -Confirm:$false
    Remove-Item -LiteralPath $PSCommandPath -Force
    $sysprep = Start-Process "$env:windir\System32\Sysprep\Sysprep.exe" `
        -ArgumentList '/generalize /oobe /shutdown /quiet' -Wait -PassThru
    if ($sysprep.ExitCode -ne 0) { throw "Sysprep exited with code $($sysprep.ExitCode)." }
} catch {
    $serial = [IO.Ports.SerialPort]::new('COM1', 115200)
    try {
        $serial.Open()
        $serial.WriteLine("Packer finalizer failed: $($_.Exception.Message)")
    } finally {
        $serial.Dispose()
    }
    exit 1
}
