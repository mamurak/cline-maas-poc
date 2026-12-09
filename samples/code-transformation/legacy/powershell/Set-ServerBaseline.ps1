<#
    Set-ServerBaseline.ps1
    Applies the standard baseline to a new Windows Server member server.
    Run as local administrator after the server has joined the domain.

    History:
      v1.0  initial version
      v1.3  added TLS registry settings
      v1.4  added cleanup task, event log sizes
    SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.
#>

$ErrorActionPreference = "SilentlyContinue"
$LogFile = "C:\Temp\baseline_" + (Get-Date -Format "yyyyMMdd_HHmm") + ".log"
New-Item -ItemType Directory -Path C:\Temp -Force | Out-Null

function Log($msg) {
    $line = (Get-Date -Format "yyyy-MM-dd HH:mm:ss") + " " + $msg
    Write-Host $line
    Add-Content -Path $LogFile -Value $line
}

Log "=== Baseline start on $env:COMPUTERNAME ==="

# ---------------------------------------------------------------- features
$features = @("SNMP-Service", "Telnet-Client", "RSAT-AD-PowerShell", "Windows-Server-Backup")
foreach ($f in $features) {
    Log "Installing feature $f"
    Install-WindowsFeature -Name $f -IncludeManagementTools
}
# remove SMB1 (security finding 2019)
Remove-WindowsFeature -Name FS-SMB1
Log "SMB1 removed"

# ---------------------------------------------------------------- services
$disable = "Spooler", "XblGameSave", "MapsBroker", "RemoteRegistry"
foreach ($s in $disable) {
    Stop-Service -Name $s -Force
    Set-Service -Name $s -StartupType Disabled
    Log "Disabled service $s"
}
Set-Service -Name W32Time -StartupType Automatic
Start-Service W32Time
w32tm /config /manualpeerlist:"ntp1.corp.example.com ntp2.corp.example.com" /syncfromflags:manual /update
Restart-Service W32Time

# ---------------------------------------------------------------- registry hardening
# disable TLS 1.0 and 1.1 server side
$protocols = "TLS 1.0", "TLS 1.1"
foreach ($p in $protocols) {
    $key = "HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols\$p\Server"
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -Path $key -Name "Enabled" -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $key -Name "DisabledByDefault" -Value 1 -PropertyType DWord -Force | Out-Null
    Log "Disabled $p"
}
# disable LLMNR
New-Item -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient" -Force | Out-Null
Set-ItemProperty -Path "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient" -Name EnableMulticast -Value 0
# legal notice
Set-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -Name legalnoticecaption -Value "Authorized use only"
Set-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -Name legalnoticetext -Value "This system is for authorized users only. Activity is logged."

# ---------------------------------------------------------------- local groups
net localgroup Administrators "CORP\GRP-Server-Admins" /add
net localgroup "Remote Desktop Users" "CORP\GRP-Server-Operators" /add
net localgroup "Event Log Readers" "CORP\svc-monitoring" /add
Log "Local group membership done"

# ---------------------------------------------------------------- time zone, power plan
tzutil /s "W. Europe Standard Time"
powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c   # high performance

# ---------------------------------------------------------------- event logs
wevtutil sl Security /ms:1073741824
wevtutil sl System /ms:268435456
wevtutil sl Application /ms:268435456
Log "Event log sizes set"

# ---------------------------------------------------------------- cleanup task
$taskName = "Temp-Cleanup"
schtasks /Delete /TN $taskName /F
schtasks /Create /TN $taskName /SC DAILY /ST 02:30 /RU SYSTEM /TR "powershell.exe -NoProfile -Command Get-ChildItem C:\Temp -Recurse | Where-Object { `$_.LastWriteTime -lt (Get-Date).AddDays(-14) } | Remove-Item -Force -Recurse"
Log "Scheduled task $taskName created"

# ---------------------------------------------------------------- page file
$cs = Get-WmiObject Win32_ComputerSystem -EnableAllPrivileges
$cs.AutomaticManagedPagefile = $false
$cs.Put() | Out-Null
$pf = Get-WmiObject Win32_PageFileSetting
$pf.InitialSize = 8192
$pf.MaximumSize = 8192
$pf.Put() | Out-Null

Log "=== Baseline finished, rebooting in 60 seconds ==="
shutdown /r /t 60 /c "Baseline applied"
