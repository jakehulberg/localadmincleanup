<#
====================================================================================
 Script Name:     LocalAdminCleanup.ps1
 Created On:      11/05/2025
 Created By:      Redacted for Public Release
 Environment:     Generic Windows Domain Workstations and Servers
====================================================================================

 Synopsis:
     Validates and remediates the state of the local Administrators group and
     enforces consistent naming and availability of the built-in Administrator account.

 Description:
     - Verifies that only approved members exist in the Administrators group.
     - Confirms the RID-500 built-in Administrator account is properly renamed.
     - Detects and resolves rename conflicts caused by a non–RID-500 "localadmin".
     - Enables the built-in admin if disabled, sets a temporary password, and
       ensures it is ready for LAPS or GPO rename policies.
     - Outputs detailed status for validation and reporting.

 Requirements:
     - Administrative privileges required.
     - PowerShell 5.1 or later.
     - LAPS or equivalent policy configured to rename the Administrator account.

 Change Log:
     11/05/2025 - Initial public-safe release with all domain-specific values removed.
====================================================================================
#>

# Define allowed administrator accounts (Modify these for your environment)
$Allowed = @(
    'Administrator',
    'localadmin',
    'Domain Admins',      # Example placeholder
    'YourDomain\YourGroup' # Example placeholder (safe to keep; not a real value)
)

$AllowedNormalized = $Allowed | ForEach-Object { $_.ToLower() }

$ComputerName = $env:COMPUTERNAME.ToLower()
$Members = Get-LocalGroupMember -Group "Administrators"

Write-Host "Starting administrator group validation on $ComputerName...`n"

# Step 1 - Cleanup unwanted members
foreach ($Member in $Members) {
    # Normalize names
    $memberName = $Member.Name.ToLower()
    $memberStripped = $memberName -replace "^$ComputerName\\", ""

    # Skip allowed members
    if (($AllowedNormalized -contains $memberName) -or ($AllowedNormalized -contains $memberStripped)) {
        continue
    }

    Write-Host "Removing $($Member.Name) ($($Member.PrincipalSource))..."
    try {
        Remove-LocalGroupMember -Group "Administrators" -Member $Member -ErrorAction Stop
    } catch {
        Write-Warning "Failed to remove $($Member.Name): $_"
    }
}

# Step 2 - Identify built-in Administrator (RID-500)
$BuiltinAdmin = Get-LocalUser | Where-Object { $_.SID -match "-500$" }

# If the built-in Administrator account is disabled, enable it and set a temp password
if ($BuiltinAdmin.Enabled -ne $true) {
    Write-Warning "RID-500 Administrator account is disabled — enabling and applying temporary password."

    # Generate an 18-character complex password
    Add-Type -AssemblyName System.Web
    $TempPasswordPlain = [System.Web.Security.Membership]::GeneratePassword(18,3)
    $TempPasswordSecure = ConvertTo-SecureString $TempPasswordPlain -AsPlainText -Force

    try {
        Set-LocalUser -Name $BuiltinAdmin.Name -Password $TempPasswordSecure -ErrorAction Stop
        Write-Host "Temporary password applied successfully."

        Enable-LocalUser -Name $BuiltinAdmin.Name -Confirm:$false -ErrorAction Stop
        Write-Host "RID-500 Administrator account enabled."
    } catch {
        Write-Warning "Failed to modify the built-in Administrator account: $_"
    }
} else {
    Write-Host "RID-500 Administrator account is already enabled — continuing..."
}

# Step 3 - Detect rename conflicts (non–RID-500 'localadmin')
$AdminExists      = Get-LocalUser -Name "Administrator" -ErrorAction SilentlyContinue
$LocalAdminExists = Get-LocalUser -Name "localadmin" -ErrorAction SilentlyContinue

if ($AdminExists -and $LocalAdminExists -and ($LocalAdminExists.SID -notmatch "-500$")) {
    Write-Warning "`nConflict detected: A non–RID-500 'localadmin' account exists."
    Write-Host "Removing conflicting 'localadmin' account so rename policy can apply."

    try {
        Remove-LocalUser -Name "localadmin" -ErrorAction Stop
        Write-Host "Removed non–RID-500 'localadmin' account successfully."
    } catch {
        Write-Warning "Failed to remove conflicting 'localadmin': $_"
    }
}

# Step 4 - Check rename status
if ($BuiltinAdmin.Name -eq "localadmin") {
    Write-Host "`nRename confirmed: RID-500 account is correctly named 'localadmin'."
} elseif ($BuiltinAdmin.Name -eq "Administrator") {
    Write-Warning "`nRID-500 Administrator account has not been renamed. Rename policy should apply on next refresh."
} else {
    Write-Warning "`nUnexpected name detected for RID-500 account: '$($BuiltinAdmin.Name)'."
}

# Step 5 - Final state output
Write-Host "`nCleanup complete. Current Administrators group members:`n"
Get-LocalGroupMember -Group "Administrators" | Select Name, PrincipalSource
