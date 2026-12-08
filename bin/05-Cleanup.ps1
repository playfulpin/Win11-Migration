# Version:  0.2.3
# Updated:  2026-12-07 CST
#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$Plan,

    [string]$VerifyReport = '',

    [switch]$AllowUnverified,

    [ValidateSet('Preview', 'Quarantine', 'Purge')]
    [string]$Mode = 'Preview',

    [string]$Vault = '',

    [string]$ConfigPath = '',

    [int]$RetentionDays = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Path $PSScriptRoot -Parent

Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Common.psm1') -Force
Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Plan.psm1') -Force

function New-RestoreScript {
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Moves
    )

    $Lines = [System.Collections.Generic.List[string]]::new()
    $Lines.Add('#Requires -Version 5.1')
    $Lines.Add('<#')
    $Lines.Add('.SYNOPSIS')
    $Lines.Add('    Restore files quarantined by bin/05-Cleanup.ps1.')
    $Lines.Add('')
    $Lines.Add('.DESCRIPTION')
    $Lines.Add('    Moves every item in this run folder back to its original path.')
    $Lines.Add('    Run it only while the quarantine folder still exists.')
    $Lines.Add('#>')
    $Lines.Add('')
    $Lines.Add('Set-StrictMode -Version Latest')
    $Lines.Add('$ErrorActionPreference = ''Stop''')
    $Lines.Add('')

    foreach ($Move in $Moves) {
        $Lines.Add(('Move-Item -LiteralPath ''{0}'' -Destination ''{1}''' -f ($Move.QuarantinedPath -replace "'", "''"), ($Move.OriginalPath -replace "'", "''")))
    }

    Set-Content -LiteralPath $Path -Value $Lines -Encoding UTF8
}

try {
    $Config = Get-MigrationConfig -Path $ConfigPath
    $Root   = Get-MigrationRoot
    $LogDir = Resolve-MigrationConfigPath -Path $Config.LogDirectory -Root $Root

    New-MigrationDirectory -Path $LogDir | Out-Null
    Initialize-MigrationLog -Path (Join-Path -Path $LogDir -ChildPath 'cleanup.log') | Out-Null

    if ([string]::IsNullOrWhiteSpace($Vault)) {
        $Vault = $Config.DefaultVaultPath
    }

    $VaultPath = Expand-MigrationPath -Path $Vault

    if (-not (Test-Path -LiteralPath $Plan)) {
        Write-MigrationLog -Level Error -Message "plan not found: $Plan"
        exit 2
    }

    $PlanObject = Read-JsonFile -Path $Plan

    if ([string]$PlanObject.Machine.ComputerName -ne $env:COMPUTERNAME) {
        Write-MigrationLog -Level Error -Message ("plan was generated on '{0}', this computer is '{1}'; refusing to act on foreign paths" -f $PlanObject.Machine.ComputerName, $env:COMPUTERNAME)
        exit 1
    }

    if ([string]::IsNullOrWhiteSpace($VerifyReport)) {
        if ($Mode -eq 'Preview') {
            Write-MigrationLog -Level Warn -Message 'preview only: no verify report supplied, gate not evaluated.'
        }
        elseif ($AllowUnverified -and $Mode -eq 'Quarantine') {
            Write-MigrationLog -Level Warn -Message '-AllowUnverified: quarantining without a verification gate; every move is logged and Restore-Quarantine.ps1 undoes it.'
        }
        else {
            Write-MigrationLog -Level Error -Message ("-Mode {0} requires -VerifyReport; only Quarantine accepts -AllowUnverified." -f $Mode)
            exit 2
        }
    }
    else {
        if (-not (Test-Path -LiteralPath $VerifyReport)) {
            Write-MigrationLog -Level Error -Message "verify report not found: $VerifyReport"
            exit 2
        }

        $VerifyObject = Read-JsonFile -Path $VerifyReport
        $Gate = Test-CleanupGate -VerifyReport $VerifyObject -Plan $PlanObject

        if (-not $Gate.Passed) {
            Write-MigrationLog -Level Error -Message ('cleanup locked: {0}' -f $Gate.Reason)
            exit 1
        }

        Write-MigrationLog -Message ('gate open: {0}' -f $Gate.Reason)
    }

    $QuarantineItems = @($PlanObject.Items | Where-Object { $_.Action -eq 'Quarantine' })
    $QuarantineRoot  = Join-Path -Path $VaultPath -ChildPath 'quarantine'
    $AllowedRoots    = @($Config.ScanRoots + $Config.InstallerRoots | ForEach-Object { Expand-MigrationPath -Path $_ })
    $StaleRoots      = @()

    if ($Config.ContainsKey('StaleFileRoots')) {
        $StaleRoots = @($Config['StaleFileRoots'])
    }

    foreach ($StaleRoot in $StaleRoots) {
        $AllowedRoots += Expand-MigrationPath -Path $StaleRoot
    }

    switch ($Mode) {
        'Preview' {
            $Bytes = [long](($QuarantineItems | Measure-Object -Property SizeBytes -Sum).Sum)
            Write-MigrationLog -Message ('plan {0}: {1} quarantine item(s), {2:N2} GB' -f $PlanObject.PlanId, $QuarantineItems.Count, ($Bytes / 1GB))

            foreach ($Item in $QuarantineItems) {
                $Safe = Test-QuarantinePathSafe -Path ([string]$Item.Path) -Roots $AllowedRoots -DenyPatterns $Config.DenyPathPatterns
                $Marker = 'ok'

                if (-not $Safe) {
                    $Marker = 'UNSAFE'
                }
                elseif (-not (Test-Path -LiteralPath ([string]$Item.Path))) {
                    $Marker = 'missing'
                }

                Write-MigrationLog -Message ('[{0}] {1} ({2:N2} MB)' -f $Marker, $Item.Path, ([double]$Item.SizeBytes / 1MB))
            }

            exit 0
        }

        'Quarantine' {
            $RunId  = New-MigrationId -Prefix 'quarantine'
            $RunDir = Join-Path -Path $QuarantineRoot -ChildPath $RunId

            New-MigrationDirectory -Path $RunDir | Out-Null

            $Moves   = [System.Collections.Generic.List[object]]::new()
            $Skipped = [System.Collections.Generic.List[object]]::new()

            foreach ($Item in $QuarantineItems) {
                $Original = [string]$Item.Path

                if ([string]::IsNullOrWhiteSpace($Original)) {
                    continue
                }

                if (-not (Test-Path -LiteralPath $Original)) {
                    Write-MigrationLog -Level Warn -Message ('already gone, skipped: {0}' -f $Original)
                    $Skipped.Add([ordered]@{ Path = $Original; Reason = 'missing' })
                    continue
                }

                if (-not (Test-QuarantinePathSafe -Path $Original -Roots $AllowedRoots -DenyPatterns $Config.DenyPathPatterns)) {
                    Write-MigrationLog -Level Warn -Message ('outside the approved roots, skipped: {0}' -f $Original)
                    $Skipped.Add([ordered]@{ Path = $Original; Reason = 'unsafe' })
                    continue
                }

                $Relative = Get-QuarantineRelativePath -Path $Original
                $Target   = Join-Path -Path $RunDir -ChildPath $Relative
                $Parent   = Split-Path -Path $Target -Parent

                if (-not $PSCmdlet.ShouldProcess($Original, ('Quarantine -> {0}' -f $Target))) {
                    continue
                }

                New-MigrationDirectory -Path $Parent | Out-Null
                Move-Item -LiteralPath $Original -Destination $Target -Force

                $Moves.Add([ordered]@{
                    OriginalPath    = $Original
                    QuarantinedPath = $Target
                    SizeBytes       = [long]$Item.SizeBytes
                    Category        = [string]$Item.Category
                })

                Write-MigrationLog -Message ('quarantined {0}' -f $Original)
            }

            $LogPath = Join-Path -Path $RunDir -ChildPath 'quarantine-log.json'
            Write-JsonFile -Path $LogPath -InputObject ([ordered]@{
                    SchemaVersion = 1
                    PlanVersion   = $Config.Version
                    RunId         = $RunId
                    CreatedAt     = (Get-Date).ToString('o')
                    Machine       = Get-MigrationMachine
                    PlanId        = [string]$PlanObject.PlanId
                    Moves         = $Moves.ToArray()
                    Skipped       = $Skipped.ToArray()
                }) | Out-Null

            New-RestoreScript -Path (Join-Path -Path $RunDir -ChildPath 'Restore-Quarantine.ps1') -Moves $Moves.ToArray()

            Write-MigrationLog -Message ('quarantined {0} item(s); skipped {1}; log {2}' -f $Moves.Count, $Skipped.Count, $LogPath)
            Write-MigrationLog -Message ('restore with: {0}' -f (Join-Path -Path $RunDir -ChildPath 'Restore-Quarantine.ps1'))

            exit 0
        }

        'Purge' {
            $Retention = [int]$Config.RetentionDays

            if ($RetentionDays -gt 0) {
                $Retention = $RetentionDays
            }

            if (-not (Test-Path -LiteralPath $QuarantineRoot)) {
                Write-MigrationLog -Message 'no quarantine folder; nothing to purge.'
                exit 0
            }

            $Cutoff = (Get-Date).AddDays(-1 * $Retention)
            $Purged = 0

            foreach ($RunDir in (Get-ChildItem -LiteralPath $QuarantineRoot -Directory -ErrorAction SilentlyContinue)) {
                if ($RunDir.Name -notmatch '^quarantine-(\d{8})-(\d{6})$') {
                    Write-MigrationLog -Level Warn -Message ('unrecognised folder, left alone: {0}' -f $RunDir.FullName)
                    continue
                }

                $Created = [datetime]::ParseExact(($Matches[1] + '-' + $Matches[2]), 'yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)

                if ($Created -ge $Cutoff) {
                    continue
                }

                if ($PSCmdlet.ShouldProcess($RunDir.FullName, 'Purge expired quarantine run')) {
                    Remove-Item -LiteralPath $RunDir.FullName -Recurse -Force
                    $Purged++
                    Write-MigrationLog -Message ('purged {0}' -f $RunDir.Name)
                }
            }

            Write-MigrationLog -Message ('purged {0} run folder(s) older than {1} day(s)' -f $Purged, $Retention)
            exit 0
        }
    }
}
catch {
    Write-MigrationLog -Level Error -Message $_.Exception.Message
    exit 1
}
<#
.SYNOPSIS
    Clean up the OLD PC after the new PC has been verified.

.DESCRIPTION
    Runs on the old PC and requires a passing verify-report.json produced by
    04-Verify.ps1 for the same plan.  Quarantine moves items into the vault
    (never deletes), writes a restore script and a move log.  Purge removes
    quarantine folders older than the retention period and touches nothing
    else.

    The plan must have been generated on this computer: a plan from another
    machine is refused, because its paths would not describe this disk.

.PARAMETER Mode
    Preview (default) reports what would happen, Quarantine moves plan items
    into the vault, Purge deletes expired quarantine runs.

.PARAMETER VerifyReport
    verify-report.json from 04-Verify.ps1.  Required for Quarantine and Purge;
    Preview runs without it because it changes nothing.

.PARAMETER AllowUnverified
    Allows Quarantine without a verify report, for cleaning the old PC before
    the new one exists.  Every move is logged and reversible; Purge still
    requires a report.

.PARAMETER RetentionDays
    Overrides the configured retention period for Purge.

.EXAMPLE
    .\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json

.EXAMPLE
    .\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -Mode Quarantine -AllowUnverified -WhatIf

.EXAMPLE
    .\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -VerifyReport .\SoftwareInventory\verify-report.json -Mode Quarantine -WhatIf

.NOTES
    Exit codes: 0 success, 1 gate refused or operational failure, 2 usage error.
#>
