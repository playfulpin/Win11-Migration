<#
Title:        Windows Software Inventory
Script Name:  Get-InstalledSoftware.ps1
Description:  Inventory installed Win32 and packaged applications, with
              executable-path discovery and CSV/JSON export.
Project:      Windows Software Inventory
Author:       mp
Date:         2026-12-05 CST
Version:      0.1.0

Options:
  -Detailed       Search application install directories for executables.
  -IncludeWindows Include entries classified as likely Windows components.
  -Export <Format> Export results as CSV, JSON, or Both (default: Both).
  -OutputDirectory <Path>
                  Directory for exported files (default: .\SoftwareInventory).
  -NoExport       Display results without creating export files.

Notes:
  - Run in PowerShell 5.1 or later. Administrator rights are not required.
  - Windows does not provide a definitive record of every application
    installed after the original OS installation. Classification is heuristic.
  - Registry entries and AppX package registrations are separate data sources.
  - Executable aliases in WindowsApps may not be ordinary executable files.
#>

[CmdletBinding()]
param(
    [switch]$Detailed,
    [switch]$IncludeWindows,
    [ValidateSet('CSV', 'JSON', 'Both')]
    [string]$Export = 'Both',
    [string]$OutputDirectory = '.\SoftwareInventory',
    [switch]$NoExport
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# -----------------------------------------------------------------------------
# Script configuration
# -----------------------------------------------------------------------------

$ScriptVersion = '0.1.0'
$CollectedAt = Get-Date
$Inventory = [System.Collections.Generic.List[object]]::new()

$UninstallRegistryPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

# -----------------------------------------------------------------------------
# Helper functions
# -----------------------------------------------------------------------------

function Get-Value {
    <#
    Description:
      Safely retrieve a property value from a registry or package object.

    Arguments:
      Object - Source object.
      Name   - Property name.

    Returns:
      Property value, or an empty string.
    #>
    param(
        [object]$Object,
        [string]$Name
    )

    if ($null -eq $Object) {
        return ''
    }

    $Property = $Object.PSObject.Properties[$Name]

    if ($null -eq $Property -or $null -eq $Property.Value) {
        return ''
    }

    return [string]$Property.Value
}

function Get-ApplicationClassification {
    <#
    Description:
      Apply a conservative heuristic to classify an inventory entry.

    Arguments:
      Name      - Application name.
      Publisher - Publisher name.
      System    - SystemComponent registry flag.

    Returns:
      WINDOWS, INSTALLED, or UNKNOWN.
    #>
    param(
        [string]$Name,
        [string]$Publisher,
        [object]$System
    )

    if ([string]$System -eq '1') {
        return 'WINDOWS'
    }

    if ($Publisher -match '^(Microsoft Corporation|Microsoft Windows)$' -and
        $Name -match '(?i)^(Update for|Security Update for|Hotfix|Windows Driver Package)') {
        return 'WINDOWS'
    }

    if ([string]::IsNullOrWhiteSpace($Name)) {
        return 'UNKNOWN'
    }

    return 'INSTALLED'
}

function Resolve-ExecutableCandidates {
    <#
    Description:
      Find likely executable files from an application's install location.
      This is intentionally limited to the supplied directory.

    Arguments:
      InstallLocation - Application installation directory.

    Returns:
      Semicolon-separated executable paths.
    #>
    param(
        [string]$InstallLocation
    )

    if ([string]::IsNullOrWhiteSpace($InstallLocation)) {
        return ''
    }

    $ExpandedPath = [Environment]::ExpandEnvironmentVariables($InstallLocation.Trim('"'))

    if (-not (Test-Path -LiteralPath $ExpandedPath -PathType Container)) {
        return ''
    }

    try {
        $Files = Get-ChildItem -LiteralPath $ExpandedPath -Filter '*.exe' `
            -File -Recurse -ErrorAction SilentlyContinue |
            Select-Object -First 30 -ExpandProperty FullName

        return ($Files -join '; ')
    }
    catch {
        Write-Verbose "Could not inspect '$ExpandedPath': $($_.Exception.Message)"
        return ''
    }
}

function Add-InventoryEntry {
    <#
    Description:
      Add a normalized application record to the inventory.

    Arguments:
      Entry - Normalized application properties.
    #>
    param(
        [hashtable]$Entry
    )

    $Inventory.Add([PSCustomObject]$Entry)
}

# -----------------------------------------------------------------------------
# Registry inventory
# -----------------------------------------------------------------------------

Write-Host 'Collecting traditional desktop application entries...' -ForegroundColor Cyan

foreach ($RegistryPath in $UninstallRegistryPaths) {
    if (-not (Test-Path -Path $RegistryPath)) {
        continue
    }

    $Entries = Get-ItemProperty -Path $RegistryPath -ErrorAction SilentlyContinue

    foreach ($Entry in $Entries) {
        $Name = Get-Value -Object $Entry -Name 'DisplayName'

        if ([string]::IsNullOrWhiteSpace($Name)) {
            continue
        }

        $Publisher = Get-Value -Object $Entry -Name 'Publisher'
        $InstallLocation = Get-Value -Object $Entry -Name 'InstallLocation'
        $InstallDate = Get-Value -Object $Entry -Name 'InstallDate'
        $Version = Get-Value -Object $Entry -Name 'DisplayVersion'
        $UninstallString = Get-Value -Object $Entry -Name 'UninstallString'
        $SystemFlag = Get-Value -Object $Entry -Name 'SystemComponent'
        $Classification = Get-ApplicationClassification `
            -Name $Name -Publisher $Publisher -System $SystemFlag

        $Executables = ''
        if ($Detailed) {
            $Executables = Resolve-ExecutableCandidates -InstallLocation $InstallLocation
        }

        Add-InventoryEntry @{
            Name             = $Name
            Publisher        = $Publisher
            Version          = $Version
            InstallDate      = $InstallDate
            InstallLocation  = $InstallLocation
            Executables      = $Executables
            PackageType      = 'Win32'
            PackageID        = Get-Value -Object $Entry -Name 'PSChildName'
            Source           = 'Registry'
            Classification   = $Classification
            UninstallString  = $UninstallString
        }
    }
}

# -----------------------------------------------------------------------------
# AppX / MSIX inventory
# -----------------------------------------------------------------------------

Write-Host 'Collecting registered AppX/MSIX packages...' -ForegroundColor Cyan

try {
    $Packages = Get-AppxPackage -AllUsers -ErrorAction Stop
}
catch {
    Write-Warning 'Could not query all users. Retrying for the current user.'
    $Packages = Get-AppxPackage -ErrorAction SilentlyContinue
}

foreach ($Package in $Packages) {
    $Name = Get-Value -Object $Package -Name 'Name'
    $Publisher = Get-Value -Object $Package -Name 'Publisher'
    $Version = Get-Value -Object $Package -Name 'Version'
    $InstallLocation = Get-Value -Object $Package -Name 'InstallLocation'
    $PackageFullName = Get-Value -Object $Package -Name 'PackageFullName'

    if ([string]::IsNullOrWhiteSpace($Name)) {
        continue
    }

    $Classification = 'INSTALLED'
    if ($Name -match '^(Microsoft\.Windows\.|Microsoft\.VCLibs|Microsoft\.NET\.Native)') {
        $Classification = 'WINDOWS'
    }

    $Executables = ''
    if ($Detailed) {
        $Executables = Resolve-ExecutableCandidates -InstallLocation $InstallLocation
    }

    Add-InventoryEntry @{
        Name             = $Name
        Publisher        = $Publisher
        Version          = $Version
        InstallDate      = ''
        InstallLocation  = $InstallLocation
        Executables      = $Executables
        PackageType      = 'AppX/MSIX'
        PackageID        = $PackageFullName
        Source           = 'Get-AppxPackage'
        Classification   = $Classification
        UninstallString  = ''
    }
}

# -----------------------------------------------------------------------------
# WinGet inventory
# -----------------------------------------------------------------------------

Write-Host 'Collecting WinGet inventory...' -ForegroundColor Cyan

$WingetCommand = Get-Command winget.exe -ErrorAction SilentlyContinue

if ($null -ne $WingetCommand) {
    try {
        $WingetOutput = & $WingetCommand.Source list --disable-interactivity 2>$null |
            Out-String

        $WingetLines = $WingetOutput -split '\r?\n' |
            Where-Object { $_.Trim() -ne '' }

        foreach ($Line in $WingetLines) {
            if ($Line -match '^\s*(Name|[-\\]+)\s*$' -or
                $Line -match '^\s*Name\s+Id\s+Version') {
                continue
            }

            # Keep the raw row: winget's table layout varies by version and locale.
            if ($Line -match '^\s*[-─]+') {
                continue
            }

            if ($Line -match '^\s*(?<Name>.+?)\s{2,}(?<Id>[A-Za-z0-9_.-]+\.[A-Za-z0-9_.-]+)\s{2,}(?<Version>\S+)') {
                $WingetName = $Matches['Name'].Trim()
                $WingetId = $Matches['Id'].Trim()
                $WingetVersion = $Matches['Version'].Trim()

                Add-InventoryEntry @{
                    Name             = $WingetName
                    Publisher        = ''
                    Version          = $WingetVersion
                    InstallDate      = ''
                    InstallLocation  = ''
                    Executables      = ''
                    PackageType      = 'WinGet'
                    PackageID        = $WingetId
                    Source           = 'winget list'
                    Classification   = 'UNKNOWN'
                    UninstallString  = ''
                }
            }
        }
    }
    catch {
        Write-Warning "WinGet inventory failed: $($_.Exception.Message)"
    }
}
else {
    Write-Verbose 'winget.exe was not found on PATH.'
}

# -----------------------------------------------------------------------------
# De-duplicate and classify output
# -----------------------------------------------------------------------------

Write-Host 'Normalizing and de-duplicating results...' -ForegroundColor Cyan

$UniqueInventory = $Inventory |
    Sort-Object Name, PackageType, PackageID -Unique

if (-not $IncludeWindows) {
    $VisibleInventory = @(
        $UniqueInventory | Where-Object { $_.Classification -ne 'WINDOWS' }
    )
}
else {
    $VisibleInventory = @($UniqueInventory)
}

# -----------------------------------------------------------------------------
# Display summary
# -----------------------------------------------------------------------------

Write-Host ''
Write-Host "Inventory completed: $($VisibleInventory.Count) entries" -ForegroundColor Green

$VisibleInventory |
    Sort-Object Name |
    Format-Table Name, Version, PackageType, Classification, InstallLocation -AutoSize

# -----------------------------------------------------------------------------
# Export results
# -----------------------------------------------------------------------------

if (-not $NoExport) {
    $ResolvedOutputDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
        $OutputDirectory
    )

    if (-not (Test-Path -LiteralPath $ResolvedOutputDirectory)) {
        New-Item -ItemType Directory -Path $ResolvedOutputDirectory -Force |
            Out-Null
    }

    $Timestamp = $CollectedAt.ToString('yyyyMMdd_HHmmss')
    $BaseName = "SoftwareInventory_$Timestamp"

    $Metadata = [PSCustomObject]@{
        ScriptVersion = $ScriptVersion
        CollectedAt   = $CollectedAt.ToString('o')
        ComputerName  = $env:COMPUTERNAME
        UserName      = $env:USERNAME
        EntryCount    = $VisibleInventory.Count
    }

    if ($Export -in @('CSV', 'Both')) {
        $CsvPath = Join-Path $ResolvedOutputDirectory "$BaseName.csv"
        $VisibleInventory |
            Sort-Object Name |
            Export-Csv -LiteralPath $CsvPath -NoTypeInformation -Encoding UTF8
        Write-Host "CSV:  $CsvPath" -ForegroundColor Green
    }

    if ($Export -in @('JSON', 'Both')) {
        $JsonPath = Join-Path $ResolvedOutputDirectory "$BaseName.json"
        [PSCustomObject]@{
            Metadata    = $Metadata
            Applications = @($VisibleInventory | Sort-Object Name)
        } |
            ConvertTo-Json -Depth 6 |
            Set-Content -LiteralPath $JsonPath -Encoding UTF8
        Write-Host "JSON: $JsonPath" -ForegroundColor Green
    }
}

Write-Host ''
Write-Host 'Note: UNKNOWN and INSTALLED classifications are provisional.' -ForegroundColor Yellow
Write-Host 'Review the results before treating them as a definitive post-install list.'
