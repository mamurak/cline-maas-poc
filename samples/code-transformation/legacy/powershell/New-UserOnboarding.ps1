<#
    New-UserOnboarding.ps1
    Creates Active Directory accounts for new staff from the HR export (CSV),
    adds them to department groups and creates the home share.

    CSV columns: FirstName;LastName;Department;Title;Manager;StartDate
    Usage: .\New-UserOnboarding.ps1 -CsvPath .\data\new-users.csv
    SYNTHETIC SAMPLE for code transformation tests. Do not run on real systems.
#>
param([string]$CsvPath = ".\data\new-users.csv")

Import-Module ActiveDirectory

$Domain      = "corp.example.com"
$BaseOU      = "OU=Staff,DC=corp,DC=example,DC=com"
$HomeServer  = "fileserver01"
$HomeRoot    = "\\$HomeServer\home$"
$InitialPwd  = ConvertTo-SecureString "CHANGE-ME-Initial-1" -AsPlainText -Force   # legacy: same initial password for everyone
$Report      = @()

# department -> OU and groups
$DeptMap = @{
    "Network Operations" = @{ OU = "OU=NetOps";   Groups = @("GRP-NetOps", "GRP-VPN-Users", "GRP-Monitoring-Read") }
    "Automation"         = @{ OU = "OU=Platform"; Groups = @("GRP-Platform", "GRP-Git-Users", "GRP-VPN-Users") }
    "Service Desk"       = @{ OU = "OU=Support";  Groups = @("GRP-ServiceDesk", "GRP-Ticket-Users") }
}

$users = Import-Csv -Path $CsvPath -Delimiter ";"

foreach ($u in $users) {
    # build sAMAccountName: first letter of first name + last name, max 20 chars, lower case
    $sam = ($u.FirstName.Substring(0,1) + $u.LastName).ToLower()
    $sam = $sam -replace "[^a-z0-9]", ""
    if ($sam.Length -gt 20) { $sam = $sam.Substring(0,20) }

    # append number if the account already exists
    $n = 1
    $base = $sam
    while (Get-ADUser -Filter "SamAccountName -eq '$sam'") {
        $n++
        $sam = $base + $n
    }

    $dept = $DeptMap[$u.Department]
    if ($dept -eq $null) {
        Write-Warning "Unknown department '$($u.Department)' for $($u.FirstName) $($u.LastName), skipping"
        continue
    }
    $ou = "$($dept.OU),$BaseOU"
    $upn = "$sam@$Domain"
    $display = "$($u.LastName), $($u.FirstName)"

    $manager = $null
    if ($u.Manager) { $manager = (Get-ADUser -Filter "SamAccountName -eq '$($u.Manager)'").DistinguishedName }

    New-ADUser -Name $display -GivenName $u.FirstName -Surname $u.LastName `
        -SamAccountName $sam -UserPrincipalName $upn -DisplayName $display `
        -Department $u.Department -Title $u.Title -Manager $manager `
        -Path $ou -AccountPassword $InitialPwd -ChangePasswordAtLogon $true `
        -Enabled $true -HomeDrive "H:" -HomeDirectory "$HomeRoot\$sam"

    foreach ($g in $dept.Groups) {
        Add-ADGroupMember -Identity $g -Members $sam
    }

    # home directory with full control for the user
    $homePath = "$HomeRoot\$sam"
    New-Item -ItemType Directory -Path $homePath | Out-Null
    $acl = Get-Acl $homePath
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule("CORP\$sam", "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow")
    $acl.AddAccessRule($rule)
    Set-Acl -Path $homePath -AclObject $acl

    $Report += [PSCustomObject]@{ Account = $sam; Name = $display; Department = $u.Department; StartDate = $u.StartDate }
    Write-Host "Created $sam ($display) in $ou"
}

# report to HR and service desk
$Report | Export-Csv -Path ".\onboarding_$(Get-Date -Format yyyyMMdd).csv" -NoTypeInformation -Delimiter ";"
$body = $Report | ConvertTo-Html -Fragment | Out-String
Send-MailMessage -To "servicedesk@corp.example.com" -Cc "hr@corp.example.com" -From "iam@corp.example.com" `
    -Subject "New accounts $(Get-Date -Format d)" -Body $body -BodyAsHtml -SmtpServer "smtp.corp.example.com"
