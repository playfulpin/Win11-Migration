# Version:  0.2.2
# Updated:  2026-12-07 CST
#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Vault,

    [string]$ConfigPath = '',

    [string]$Plan = '',

    [switch]$DeepHash,

    [string]$OutputDirectory = '',

    [switch]$SkipApps
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Path $PSScriptRoot -Parent

Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Common.psm1') -Force

function Add-VerifyResult {
    param(
        [Parameter(Mandatory)]
        [string]$Category,

        [Parameter(Mandatory)]
        [string]$Name,

        [bool]$MustCarry = $true,

        [Parameter(Mandatory)]
        [ValidateSet('Verified', 'Missing', 'Mismatch', 'Skipped')]
        [string]$Status,

        [string]$Detail = ''
    )

    return [PSCustomObject][ordered]@{
        Category  = $Category
        Name      = $Name
        MustCarry = $MustCarry
        Status    = $Status
        Detail    = $Detail
    }
}

function Get-TreeFingerprint {
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [switch]$Hash
    )

    $Files = @(Get-ChildItem -LiteralPath $Path -File -Recurse -ErrorAction SilentlyContinue)

    if (-not $Hash) {
        return [PSCustomObject]@{
            Count  = $Files.Count
            Bytes  = [long](($Files | Measure-Object -Property Length -Sum).Sum)
            Hashes = $null
        }
    }

    $Hashes = @{}

    foreach ($File in $Files) {
        $Relative = $File.FullName.Substring($Path.Length).TrimStart('\')

        try {
            $Hashes[$Relative] = Get-MigrationFileHash -Path $File.FullName
        }
        catch {
            $Hashes[$Relative] = 'UNREADABLE'
        }
    }

    return [PSCustomObject]@{
        Count  = $Files.Count
        Bytes  = [long](($Files | Measure-Object -Property Length -Sum).Sum)
        Hashes = $Hashes
    }
}

try {
    $VaultPath = Expand-MigrationPath -Path $Vault
    $Config    = Get-MigrationConfig -Path $ConfigPath
    $Root      = Get-MigrationRoot
    $LogDir = Resolve-MigrationConfigPath -Path $Config.LogDirectory -Root $Root

    if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
        $OutputDirectory = $Config.OutputDirectory
    }

    $OutputDirectory = Resolve-MigrationConfigPath -Path $OutputDirectory -Root $Root

    New-MigrationDirectory -Path $LogDir | Out-Null
    New-MigrationDirectory -Path $OutputDirectory | Out-Null
    Initialize-MigrationLog -Path (Join-Path -Path $LogDir -ChildPath 'verify.log') | Out-Null

    $ManifestPath = Join-Path -Path $VaultPath -ChildPath 'manifests\capture-manifest.json'

    if (-not (Test-Path -LiteralPath $ManifestPath)) {
        throw "capture manifest not found: $ManifestPath (run 02-Capture.ps1 first)"
    }

    $Manifest = Read-JsonFile -Path $ManifestPath
    Write-MigrationLog -Message ('04-Verify {0}: manifest {1} captured on {2}' -f $Config.Version, $Manifest.CaptureId, $Manifest.Machine.ComputerName)

    $Results = [System.Collections.Generic.List[object]]::new()

    # Configuration files and directories.
    foreach ($Item in $Manifest.ConfigFiles) {
        if (-not [bool]$Item.Captured) {
            $Results.Add((Add-VerifyResult -Category 'ConfigFile' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Skipped' -Detail 'not present on the source PC'))
            continue
        }

        $Target = [string]$Item.TargetPath

        if (-not (Test-Path -LiteralPath $Target)) {
            $Results.Add((Add-VerifyResult -Category 'ConfigFile' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Missing' -Detail $Target))
            continue
        }

        if ($Item.IsDirectory) {
            $Patterns = @(Get-ObjectPropertyValue -InputObject $Item -Name 'Patterns' | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
            $Count = @(Get-ChildItem -LiteralPath $Target -File -Recurse -Force -ErrorAction SilentlyContinue).Count

            if ($Patterns.Count -gt 0) {
                $Count = @(Get-ChildItem -LiteralPath $Target -File -Force -ErrorAction SilentlyContinue | Where-Object {
                        $Name = $_.Name
                        $null -ne ($Patterns | Where-Object { $Name -like $_ })
                    }).Count
            }

            if ($Count -ge [int]$Item.FileCount) {
                $Results.Add((Add-VerifyResult -Category 'ConfigFile' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Verified' -Detail ("{0} files" -f $Count)))
            }
            else {
                $Results.Add((Add-VerifyResult -Category 'ConfigFile' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Mismatch' -Detail ("{0} of {1} files" -f $Count, $Item.FileCount)))
            }

            continue
        }

        $Hash = Get-MigrationFileHash -Path $Target

        if ($Hash -eq [string]$Item.Sha256) {
            $Results.Add((Add-VerifyResult -Category 'ConfigFile' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Verified' -Detail $Target))
        }
        else {
            $Results.Add((Add-VerifyResult -Category 'ConfigFile' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Mismatch' -Detail 'content differs from the captured copy'))
        }
    }

    # Registry keys.
    foreach ($Item in $Manifest.RegistryKeys) {
        if (-not [bool]$Item.Captured) {
            $Results.Add((Add-VerifyResult -Category 'RegistryKey' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Skipped' -Detail 'not exported'))
            continue
        }

        & reg.exe query ([string]$Item.Key) | Out-Null

        if ($LASTEXITCODE -eq 0) {
            $Results.Add((Add-VerifyResult -Category 'RegistryKey' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Verified' -Detail ([string]$Item.Key)))
        }
        else {
            $Results.Add((Add-VerifyResult -Category 'RegistryKey' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Missing' -Detail ([string]$Item.Key)))
        }
    }

    # Applications: informational only. A fresh install will not reproduce
    # driver packages, OEM utilities or every runtime, so applications cannot
    # gate the cleanup; only artefacts this pipeline actually captured can.
    if (-not $SkipApps) {
        $Installed = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($Entry in (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue)) {
            $DisplayName = Get-ObjectPropertyValue -InputObject $Entry -Name 'DisplayName'

            if (-not [string]::IsNullOrWhiteSpace($DisplayName)) {
                $Installed.Add($DisplayName) | Out-Null
            }
        }

        $AppxNames = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($Package in (Get-AppxPackage -ErrorAction SilentlyContinue)) {
            $PackageName = Get-ObjectPropertyValue -InputObject $Package -Name 'Name'

            if (-not [string]::IsNullOrWhiteSpace($PackageName)) {
                $AppxNames.Add($PackageName) | Out-Null
            }
        }

        foreach ($Item in $Manifest.Apps) {
            $Name = [string]$Item.Name

            if ($Item.PackageType -eq 'AppX') {
                $Found  = $AppxNames.Contains($Name)
                $Detail = if ($Found) { 'AppX registered' } else { 'AppX not registered' }
            }
            else {
                $Found  = $Installed.Contains($Name)
                $Detail = if ($Found) { 'uninstall entry present' } else { 'no uninstall entry' }
            }

            $Status = if ($Found) { 'Verified' } else { 'Missing' }

            $Results.Add((Add-VerifyResult -Category 'Application' -Name $Name -MustCarry $false -Status $Status -Detail $Detail))
        }
    }

    # WSL distros.
    foreach ($Item in $Manifest.WslDistros) {
        $Wsl = Get-Command -Name 'wsl.exe' -ErrorAction SilentlyContinue

        if ($null -eq $Wsl) {
            $Results.Add((Add-VerifyResult -Category 'WslDistro' -Name $Item.Name -Status 'Skipped' -Detail 'wsl.exe not available'))
            continue
        }

        $Raw = (& $Wsl.Source --list --quiet 2>$null | Out-String) -replace "`0", ''
        $Names = @($Raw -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ })

        if ($Names -contains [string]$Item.Name) {
            $Results.Add((Add-VerifyResult -Category 'WslDistro' -Name $Item.Name -Status 'Verified' -Detail 'registered'))
        }
        else {
            $Results.Add((Add-VerifyResult -Category 'WslDistro' -Name $Item.Name -Status 'Missing' -Detail 'not registered'))
        }
    }

    # File trees.
    foreach ($Item in $Manifest.FileTrees) {
        if (-not [bool]$Item.Copied) {
            $Results.Add((Add-VerifyResult -Category 'FileTree' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Skipped' -Detail 'not copied (02-Capture.ps1 ran without -CopyTrees)'))
            continue
        }

        $Source = [string]$Item.SourcePath

        if (-not (Test-Path -LiteralPath $Source)) {
            $Results.Add((Add-VerifyResult -Category 'FileTree' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Missing' -Detail $Source))
            continue
        }

        $Current = Get-TreeFingerprint -Path $Source -Hash:$DeepHash

        if ($Current.Count -ne [int]$Item.FileCount) {
            $Results.Add((Add-VerifyResult -Category 'FileTree' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Mismatch' -Detail ("{0} files, expected {1}" -f $Current.Count, $Item.FileCount)))
            continue
        }

        if ($null -ne $Current.Hashes) {
            $VaultTree = [string]$Item.VaultPath
            $VaultPrint = Get-TreeFingerprint -Path $VaultTree -Hash

            $Different = 0

            foreach ($Key in $Current.Hashes.Keys) {
                if (-not $VaultPrint.Hashes.ContainsKey($Key) -or $VaultPrint.Hashes[$Key] -ne $Current.Hashes[$Key]) {
                    $Different++
                }
            }

            if ($Different -eq 0) {
                $Results.Add((Add-VerifyResult -Category 'FileTree' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Verified' -Detail ("{0} files, hashes match" -f $Current.Count)))
            }
            else {
                $Results.Add((Add-VerifyResult -Category 'FileTree' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Mismatch' -Detail ("{0} file(s) differ" -f $Different)))
            }

            continue
        }

        if ($Current.Bytes -eq [long]$Item.TotalBytes) {
            $Results.Add((Add-VerifyResult -Category 'FileTree' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Verified' -Detail ("{0} files, {1:N2} GB" -f $Current.Count, ($Current.Bytes / 1GB))))
        }
        else {
            $Results.Add((Add-VerifyResult -Category 'FileTree' -Name $Item.Name -MustCarry ([bool]$Item.MustCarry) -Status 'Mismatch' -Detail ("{0:N2} GB, expected {1:N2} GB" -f ($Current.Bytes / 1GB), ([double]$Item.TotalBytes / 1GB))))
        }
    }

    $ResultsArray = $Results.ToArray()
    $GateItems = @($ResultsArray | Where-Object { $_.MustCarry -and $_.Status -ne 'Skipped' })
    $Verified  = @($GateItems | Where-Object { $_.Status -eq 'Verified' }).Count
    $Total     = $GateItems.Count
    $GatePassed = ($Total -gt 0 -and $Verified -eq $Total)

    $PlanIdValue = ''

    if (-not [string]::IsNullOrWhiteSpace($Plan)) {
        $PlanObject = Read-JsonFile -Path $Plan
        $PlanIdValue = [string]$PlanObject.PlanId
    }

    if ([string]::IsNullOrWhiteSpace($PlanIdValue)) {
        Write-MigrationLog -Level Warn -Message 'no -Plan supplied: the report cannot unlock cleanup.'
    }

    $Report = [ordered]@{
        SchemaVersion      = 1
        PlanVersion        = $Config.Version
        GeneratedAt        = (Get-Date).ToString('o')
        Machine            = Get-MigrationMachine
        Vault              = $VaultPath
        CaptureId          = [string]$Manifest.CaptureId
        PlanId             = $PlanIdValue
        MustCarryTotal     = $Total
        MustCarryVerified  = $Verified
        GatePassed         = $GatePassed
        DeepHash           = [bool]$DeepHash
        Results            = $ResultsArray
    }

    $ReportPath = Join-Path -Path $OutputDirectory -ChildPath 'verify-report.json'
    Write-JsonFile -Path $ReportPath -InputObject $Report | Out-Null

    $ByStatus = $ResultsArray | Group-Object -Property Status

    foreach ($Group in $ByStatus) {
        Write-MigrationLog -Message ('{0}: {1}' -f $Group.Name, $Group.Count)
    }

    Write-MigrationLog -Message ('report: {0}' -f $ReportPath)

    if ($GatePassed) {
        Write-MigrationLog -Message ('gate PASSED: {0}/{1} required items verified' -f $Verified, $Total)
        exit 0
    }

    Write-MigrationLog -Level Error -Message ('gate FAILED: {0}/{1} required items verified; cleanup stays locked' -f $Verified, $Total)

    foreach ($Failure in ($GateItems | Where-Object { $_.Status -ne 'Verified' })) {
        Write-MigrationLog -Level Error -Message ('{0}: {1} ({2})' -f $Failure.Category, $Failure.Name, $Failure.Detail)
    }

    exit 1
}
catch {
    Write-MigrationLog -Level Error -Message $_.Exception.Message
    exit 1
}
<#
.SYNOPSIS
    Verify that a capture was restored on this PC.

.DESCRIPTION
    Runs on the NEW PC.  Verifies the artefacts this pipeline captured and
    writes verify-report.json.  GatePassed is what 05-Cleanup.ps1 requires:
    cleanup on the old PC is refused until every required artefact is
    verified.  Installed applications are reported but never gate cleanup, as
    a fresh install does not reproduce every registry entry.

    Items that were never captured (a source that did not exist, or a tree
    skipped because 02-Capture.ps1 ran without -CopyTrees) are reported as
    Skipped and excluded from the gate count rather than counted as failures.

.PARAMETER Plan
    Optional cleanup-plan.json.  Its PlanId is recorded so the gate can only
    unlock the plan it was produced for.

.PARAMETER DeepHash
    Hash every file in the captured trees instead of comparing count and
    total bytes.  Slow, but the strongest check.

.EXAMPLE
    .\bin\04-Verify.ps1 -Vault E:\MigrationVault -Plan .\SoftwareInventory\cleanup-plan.json

.NOTES
    Exit codes: 0 gate passed, 1 gate failed or operational failure, 2 usage error.
#>
