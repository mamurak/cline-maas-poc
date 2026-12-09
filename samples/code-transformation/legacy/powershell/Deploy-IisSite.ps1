<#
    Deploy-IisSite.ps1
    Deploys or updates the intranet web application on an IIS server.

    Usage:  .\Deploy-IisSite.ps1 -Version 2.4.1 [-Env PROD]

    Requires: IIS with WebAdministration module, certificate in LocalMachine\My.
    SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.
#>
param(
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$Env = "TEST"
)

Import-Module WebAdministration

$SiteName    = "Intranet"
$PoolName    = "IntranetPool"
$SiteRoot    = "D:\Web\Intranet"
$ReleaseShare = "\\fileserver01.corp.example.com\releases\intranet"
$HostHeader  = if ($Env -eq "PROD") { "intranet.corp.example.com" } else { "intranet-test.corp.example.com" }
$DbServer    = if ($Env -eq "PROD") { "sql01.corp.example.com" } else { "sql-test01.corp.example.com" }
$CertSubject = "CN=$HostHeader"

Write-Host "Deploying $SiteName version $Version to $Env ($HostHeader)"

# ---- app pool --------------------------------------------------------------
if (!(Test-Path "IIS:\AppPools\$PoolName")) {
    New-WebAppPool -Name $PoolName
}
Set-ItemProperty "IIS:\AppPools\$PoolName" -Name managedRuntimeVersion -Value "v4.0"
Set-ItemProperty "IIS:\AppPools\$PoolName" -Name processModel.identityType -Value 2   # NetworkService
Set-ItemProperty "IIS:\AppPools\$PoolName" -Name recycling.periodicRestart.time -Value "00:00:00"
Set-ItemProperty "IIS:\AppPools\$PoolName" -Name recycling.periodicRestart.schedule -Value @{value = "03:00:00"}

# ---- content ---------------------------------------------------------------
Stop-WebAppPool -Name $PoolName
Start-Sleep -Seconds 10

if (Test-Path $SiteRoot) {
    $backup = "D:\Web\Backup\Intranet_" + (Get-Date -Format "yyyyMMddHHmmss")
    Copy-Item $SiteRoot $backup -Recurse
    Write-Host "Backup created: $backup"
    Remove-Item "$SiteRoot\*" -Recurse -Force
} else {
    New-Item -ItemType Directory -Path $SiteRoot | Out-Null
}

$package = Join-Path $ReleaseShare "intranet-$Version.zip"
if (!(Test-Path $package)) {
    Write-Host "ERROR: package $package not found" -ForegroundColor Red
    Start-WebAppPool -Name $PoolName
    exit 1
}
Expand-Archive -Path $package -DestinationPath $SiteRoot -Force

# ---- configuration ---------------------------------------------------------
$webConfig = Join-Path $SiteRoot "web.config"
$content = Get-Content $webConfig -Raw
$content = $content.Replace("__DBSERVER__", $DbServer)
$content = $content.Replace("__ENVIRONMENT__", $Env)
$content = $content.Replace("__DBPASSWORD__", "CHANGE-ME-db-password")   # TODO move to vault
Set-Content -Path $webConfig -Value $content

# ---- site and bindings -----------------------------------------------------
if (!(Get-Website -Name $SiteName)) {
    New-Website -Name $SiteName -PhysicalPath $SiteRoot -ApplicationPool $PoolName -HostHeader $HostHeader -Port 80
}
Set-ItemProperty "IIS:\Sites\$SiteName" -Name physicalPath -Value $SiteRoot

$https = Get-WebBinding -Name $SiteName -Protocol https
if ($https -eq $null) {
    New-WebBinding -Name $SiteName -Protocol https -Port 443 -HostHeader $HostHeader -SslFlags 1
}
$cert = Get-ChildItem Cert:\LocalMachine\My | Where-Object { $_.Subject -eq $CertSubject } | Sort-Object NotAfter -Descending | Select-Object -First 1
if ($cert) {
    $binding = Get-WebBinding -Name $SiteName -Protocol https
    $binding.AddSslCertificate($cert.Thumbprint, "My")
} else {
    Write-Host "WARNING: no certificate for $CertSubject, https will not work" -ForegroundColor Yellow
}

# remove default site if still there
if (Get-Website -Name "Default Web Site") { Remove-Website -Name "Default Web Site" }

# ---- start and check -------------------------------------------------------
Start-WebAppPool -Name $PoolName
Start-Website -Name $SiteName

$ok = $false
for ($i = 1; $i -le 10; $i++) {
    try {
        $r = Invoke-WebRequest -Uri "http://localhost/health" -Headers @{Host = $HostHeader} -UseBasicParsing -TimeoutSec 5
        if ($r.StatusCode -eq 200 -and $r.Content -match $Version) { $ok = $true; break }
    } catch { }
    Write-Host "waiting for site ($i/10)..."
    Start-Sleep -Seconds 6
}

if ($ok) {
    Write-Host "Deployment of $Version successful" -ForegroundColor Green
    Send-MailMessage -To "webteam@corp.example.com" -From "deploy@corp.example.com" -Subject "Intranet $Version deployed to $Env" -Body "OK" -SmtpServer "smtp.corp.example.com"
} else {
    Write-Host "Health check failed, rolling back" -ForegroundColor Red
    Stop-WebAppPool -Name $PoolName
    Remove-Item "$SiteRoot\*" -Recurse -Force
    Copy-Item "$backup\*" $SiteRoot -Recurse
    Start-WebAppPool -Name $PoolName
    exit 2
}
