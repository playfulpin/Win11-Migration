# Version:  0.2.3
# Updated:  2026-12-07 CST
#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$Vault,

    [string]$ConfigPath = '',

    [string]$Plan = '',

    [switch]$SkipWingetImport,

    [switch]$ApplyHardening,

    [switch]$RestoreRegistry,

    [switch]$Force,

    [string]$OutputDirectory = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Path $PSScriptRoot -Parent

Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Common.psm1') -Force

function Restore-ConfigItem {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [object]$Item,

        [Parameter(Mandatory)]
        [bool]$Overwrite
    )

    if (-not [bool]$Item.Captured) {
        return 'NotCaptured'
    }

    $Target = [string]$Item.TargetPath
    $Source = [string]$Item.VaultPath

    if (-not (Test-Path -LiteralPath $Source)) {
        Write-MigrationLog -Level Warn -Message ('vault item missing: {0}' -f $Source)
        return 'MissingFromVault'
    }

    if ($Item.IsDirectory) {
        $Patterns = @(Get-ObjectPropertyValue -InputObject $Item -Name 'Patterns' | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })

        if ($Patterns.Count -gt 0) {
            if (-not $PSCmdlet.ShouldProcess($Target, 'Restore matching files')) {
                return 'WhatIf'
            }

            New-MigrationDirectory -Path $Target | Out-Null
            $Restored = 0

            foreach ($File in (Get-ChildItem -LiteralPath $Source -File -Force)) {
                $Destination = Join-Path -Path $Target -ChildPath $File.Name

                if ((Test-Path -LiteralPath $Destination) -and -not $Overwrite) {
                    continue
                }

                Copy-Item -LiteralPath $File.FullName -Destination $Destination -Force
                $Restored++
            }

            if ($Restored -eq 0) {
                Write-MigrationLog -Level Warn -Message ('no files restored, target already populated: {0}' -f $Target)
                return 'Kept'
            }

            return 'Restored'
        }

        if ((Test-Path -LiteralPath $Target) -and -not $Overwrite) {
            Write-MigrationLog -Level Warn -Message ('exists, not overwritten (use -Force): {0}' -f $Target)
            return 'Kept'
        }

        if ($PSCmdlet.ShouldProcess($Target, 'Restore directory')) {
            New-MigrationDirectory -Path $Target | Out-Null
            Copy-Item -Path (Join-Path -Path $Source -ChildPath '*') -Destination $Target -Recurse -Force
            return 'Restored'
        }

        return 'WhatIf'
    }

    if ((Test-Path -LiteralPath $Target) -and -not $Overwrite) {
        Write-MigrationLog -Level Warn -Message ('exists, not overwritten (use -Force): {0}' -f $Target)
        return 'Kept'
    }

    $Parent = Split-Path -Path $Target -Parent

    if ($PSCmdlet.ShouldProcess($Target, 'Restore file')) {
        New-MigrationDirectory -Path $Parent | Out-Null
        Copy-Item -LiteralPath $Source -Destination $Target -Force
        return 'Restored'
    }

    return 'WhatIf'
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
    Initialize-MigrationLog -Path (Join-Path -Path $LogDir -ChildPath 'build.log') | Out-Null

    $ManifestPath = Join-Path -Path $VaultPath -ChildPath 'manifests\capture-manifest.json'

    if (-not (Test-Path -LiteralPath $ManifestPath)) {
        throw "capture manifest not found: $ManifestPath (run 02-Capture.ps1 first)"
    }

    $Manifest = Read-JsonFile -Path $ManifestPath
    Write-MigrationLog -Message ('03-Build {0}: manifest {1} from {2}' -f $Config.Version, $Manifest.CaptureId, $Manifest.Machine.ComputerName)

    $Report = [ordered]@{
        SchemaVersion  = 1
        PlanVersion    = $Config.Version
        StartedAt      = (Get-Date).ToString('o')
        Machine        = Get-MigrationMachine
        ManifestPath   = $ManifestPath
        WingetImport   = 'Skipped'
        ManualApps     = 0
        ConfigRestored = 0
        ConfigKept     = 0
        Registry       = 'Skipped'
        Hardening      = 0
        Errors         = @()
    }

    # 1. Packages.
    $WingetFile = Join-Path -Path $VaultPath -ChildPath 'inventory\winget-export.json'

    if ($SkipWingetImport) {
        Write-MigrationLog -Level Warn -Message 'winget import skipped (-SkipWingetImport)'
    }
    elseif (-not (Test-Path -LiteralPath $WingetFile)) {
        Write-MigrationLog -Level Warn -Message ('no winget export in vault: {0}' -f $WingetFile)
        $Report.WingetImport = 'NoExport'
    }
    else {
        $Winget = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue

        if ($null -eq $Winget) {
            Write-MigrationLog -Level Error -Message 'winget.exe is not on PATH; install App Installer first.'
            $Report.WingetImport = 'NoWinget'
            $Report.Errors += 'winget.exe missing'
        }
        elseif ($PSCmdlet.ShouldProcess($WingetFile, 'winget import')) {
            & $Winget.Source import --import-file $WingetFile --accept-package-agreements --accept-source-agreements --disable-interactivity
            $Code = $LASTEXITCODE

            if ($Code -eq 0) {
                $Report.WingetImport = 'Succeeded'
            }
            else {
                $Report.WingetImport = "Failed($Code)"
                $Report.Errors += "winget import exit $Code"
                Write-MigrationLog -Level Error -Message ('winget import failed with exit {0}' -f $Code)
            }
        }
    }

    # 2. Manual install list: registry apps that winget does not report.
    $ManualApps = @($Manifest.Apps | Where-Object { $_.PackageType -eq 'Win32' })
    $ManualPath = Join-Path -Path $OutputDirectory -ChildPath 'manual-install-list.csv'
    $ManualApps | Export-Csv -LiteralPath $ManualPath -NoTypeInformation -Encoding UTF8
    $Report.ManualApps = $ManualApps.Count
    Write-MigrationLog -Message ('manual review list ({0} entries): {1}' -f $ManualApps.Count, $ManualPath)

    # 3. Configuration files.
    foreach ($Item in $Manifest.ConfigFiles) {
        $Outcome = Restore-ConfigItem -Item $Item -Overwrite ([bool]$Force)

        if ($Outcome -eq 'Restored') {
            $Report.ConfigRestored++
        }
        elseif ($Outcome -eq 'Kept') {
            $Report.ConfigKept++
        }
    }

    # 4. Registry, opt-in.
    if ($RestoreRegistry) {
        $Imported = 0

        foreach ($Item in $Manifest.RegistryKeys) {
            if (-not [bool]$Item.Captured) {
                continue
            }

            if ($PSCmdlet.ShouldProcess([string]$Item.Key, 'reg import')) {
                & reg.exe import ([string]$Item.VaultPath) | Out-Null

                if ($LASTEXITCODE -eq 0) {
                    $Imported++
                }
                else {
                    $Report.Errors += ('reg import failed for {0}' -f $Item.Key)
                }
            }
        }

        $Report.Registry = "Imported:$Imported"
    }

    # 5. Hardening, on the new PC only.
    if ($ApplyHardening) {
        if ([string]::IsNullOrWhiteSpace($Plan)) {
            throw '-ApplyHardening requires -Plan <cleanup-plan.json>.'
        }

        $PlanObject = Read-JsonFile -Path $Plan
        $Applied = 0

        foreach ($Item in $PlanObject.Items) {
            $Action = [string]$Item.Action

            if ($Action -ne 'DisableService' -and $Action -ne 'DisableTask') {
                continue
            }

            if (-not $PSCmdlet.ShouldProcess([string]$Item.Name, $Action)) {
                continue
            }

            try {
                if ($Action -eq 'DisableService') {
                    Set-Service -Name ([string]$Item.Name) -StartupType Disabled -ErrorAction Stop
                }
                else {
                    Disable-ScheduledTask -TaskName ([string]$Item.Name) -TaskPath ([string]$Item.Identifier) -ErrorAction Stop | Out-Null
                }

                $Applied++
            }
            catch {
                $Message = ('hardening failed for {0}: {1}' -f $Item.Name, $_.Exception.Message)
                $Report.Errors += $Message
                Write-MigrationLog -Level Warn -Message $Message
            }
        }

        $Report.Hardening = $Applied
    }

    $Report.FinishedAt = (Get-Date).ToString('o')
    Write-JsonFile -Path (Join-Path -Path $OutputDirectory -ChildPath 'build-report.json') -InputObject $Report | Out-Null

    Write-MigrationLog -Message ('config restored: {0}; kept: {1}; hardening applied: {2}' -f $Report.ConfigRestored, $Report.ConfigKept, $Report.Hardening)

    if ($Report.Errors.Count -gt 0) {
        foreach ($ErrorText in $Report.Errors) {
            Write-MigrationLog -Level Error -Message $ErrorText
        }

        exit 1
    }

    exit 0
}
catch {
    Write-MigrationLog -Level Error -Message $_.Exception.Message
    exit 1
}
<#
.SYNOPSIS
    Rebuild this PC from a capture vault.

.DESCRIPTION
    Runs on the NEW PC.  Installs packages with `winget import`, restores the
    captured configuration files and WSL export guidance, and (when asked)
    applies the hardening items from the cleanup plan.  Registry keys are
    imported only with -RestoreRegistry because a wholesale import overwrites
    current user settings.

.PARAMETER Vault
    Vault produced by 02-Capture.ps1.

.PARAMETER ApplyHardening
    Apply DisableService and DisableTask items from the plan.  Requires -Plan.

.PARAMETER RestoreRegistry
    Import the exported .reg files.  Off by default.

.PARAMETER Force
    Overwrite configuration files that already exist.

.EXAMPLE
    .\bin\03-Build.ps1 -Vault E:\MigrationVault -WhatIf

.EXAMPLE
    .\bin\03-Build.ps1 -Vault E:\MigrationVault -ApplyHardening -Plan .\SoftwareInventory\cleanup-plan.json

.NOTES
    Exit codes: 0 success, 1 operational failure, 2 usage error.
#>
