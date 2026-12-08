# Version:  0.2.2
# Updated:  2026-12-07 CST
#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$ConfigPath = '',

    [string]$OutputDirectory = '',

    [switch]$SkipDuplicates,

    [string[]]$ScanRoot = @(),

    [switch]$SkipServices,

    [switch]$SkipTasks
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Path $PSScriptRoot -Parent

Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Common.psm1') -Force
Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Inventory.psm1') -Force
Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Plan.psm1') -Force

function Resolve-ScanRoot {
    param(
        [Parameter(Mandatory)]
        [hashtable]$Config,

        [string[]]$Override = @()
    )

    $Roots = [System.Collections.Generic.List[string]]::new()
    $Source = $Config.ScanRoots

    if ($Override.Count -gt 0) {
        $Source = $Override
    }

    foreach ($Item in $Source) {
        $Roots.Add((Expand-MigrationPath -Path $Item))
    }

    return $Roots.ToArray()
}

function Get-PlanSummary {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Items
    )

    $Summary = [ordered]@{
        Total            = $Items.Count
        Kept             = 0
        Uninstall        = 0
        DisableService   = 0
        DisableTask      = 0
        Quarantine       = 0
        ReclaimableBytes = [long]0
    }

    foreach ($Item in $Items) {
        switch ([string]$Item.Action) {
            'Keep'           { $Summary.Kept++ }
            'Uninstall'      { $Summary.Uninstall++ }
            'DisableService' { $Summary.DisableService++ }
            'DisableTask'    { $Summary.DisableTask++ }
            'Quarantine'     {
                $Summary.Quarantine++
                $Summary.ReclaimableBytes += [long]$Item.SizeBytes
            }
        }
    }

    return $Summary
}

function Write-AuditReport {
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [object]$Plan
    )

    $Lines = [System.Collections.Generic.List[string]]::new()
    $Lines.Add(('PC CLEANUP AUDIT ({0})' -f $Plan.GeneratedAt))
    $Lines.Add(('Machine  : {0}\{1}' -f $Plan.Machine.Domain, $Plan.Machine.UserName))
    $Lines.Add(('PlanId   : {0}' -f $Plan.PlanId))
    $Lines.Add(('Version  : {0}' -f $Plan.PlanVersion))
    $Lines.Add('=' * 78)
    $Lines.Add(('Total items        : {0}' -f $Plan.Summary.Total))
    $Lines.Add(('Uninstall          : {0}' -f $Plan.Summary.Uninstall))
    $Lines.Add(('Disable service    : {0}' -f $Plan.Summary.DisableService))
    $Lines.Add(('Disable task       : {0}' -f $Plan.Summary.DisableTask))
    $Lines.Add(('Quarantine         : {0}' -f $Plan.Summary.Quarantine))
    $Lines.Add(('Reclaimable        : {0:N2} GB' -f ([double]$Plan.Summary.ReclaimableBytes / 1GB)))
    $Lines.Add('')

    foreach ($Category in @('Application', 'Service', 'Task', 'DuplicateFile', 'InstallerCache')) {
        $CategoryItems = @($Plan.Items | Where-Object { $_.Category -eq $Category -and $_.Action -ne 'Keep' })

        if ($CategoryItems.Count -eq 0) {
            continue
        }

        $Lines.Add(('--- {0} ({1}) ---' -f $Category.ToUpperInvariant(), $CategoryItems.Count))

        foreach ($Item in ($CategoryItems | Sort-Object -Property Action, Risk, Name)) {
            $Lines.Add(('[{0}/{1}] {2}' -f $Item.Action, $Item.Risk, $Item.Name))

            if (-not [string]::IsNullOrWhiteSpace([string]$Item.Path)) {
                $Lines.Add(('    path     : {0}' -f $Item.Path))
            }

            if (-not [string]::IsNullOrWhiteSpace([string]$Item.Evidence)) {
                $Lines.Add(('    evidence : {0}' -f $Item.Evidence))
            }
        }

        $Lines.Add('')
    }

    Set-Content -LiteralPath $Path -Value $Lines -Encoding UTF8
}

try {
    $Config   = Get-MigrationConfig -Path $ConfigPath
    $Root     = Get-MigrationRoot
    $LogDir = Resolve-MigrationConfigPath -Path $Config.LogDirectory -Root $Root
    $Output = $Config.OutputDirectory

    if (-not [string]::IsNullOrWhiteSpace($OutputDirectory)) {
        $Output = $OutputDirectory
    }

    $Output = Resolve-MigrationConfigPath -Path $Output -Root $Root

    New-MigrationDirectory -Path $LogDir | Out-Null
    New-MigrationDirectory -Path $Output | Out-Null
    Initialize-MigrationLog -Path (Join-Path -Path $LogDir -ChildPath 'audit.log') | Out-Null

    Write-MigrationLog -Message ('01-Audit {0} on {1}' -f $Config.Version, $env:COMPUTERNAME)

    $Items = [System.Collections.Generic.List[object]]::new()

    Write-MigrationLog -Message 'collecting application inventory'
    $Applications = @(Get-InstalledApplication)
    $Applications | Export-Csv -LiteralPath (Join-Path -Path $Output -ChildPath 'apps.csv') -NoTypeInformation -Encoding UTF8
    Write-MigrationLog -Message ('inventory: {0} entries' -f $Applications.Count)

    $Winget = Export-WinGetPackageList -Path (Join-Path -Path $Output -ChildPath 'winget-export.json')

    if ($Winget.Success) {
        Write-MigrationLog -Message ('winget export: {0} packages -> {1}' -f $Winget.PackageCount, $Winget.Path)
    }
    else {
        Write-MigrationLog -Level Warn -Message $Winget.Message
    }

    foreach ($Application in $Applications) {
        if ($Application.Classification -eq 'WINDOWS') {
            continue
        }

        $Items.Add((Get-ApplicationPlanItem -Application $Application -Config $Config))
    }

    if (-not $SkipServices) {
        Write-MigrationLog -Message 'auditing services'

        foreach ($Service in (Get-Service -ErrorAction SilentlyContinue)) {
            $Item = Get-ServicePlanItem -Service $Service -Config $Config

            if ($Item.Action -ne 'Keep') {
                $Items.Add($Item)
            }
        }
    }

    if (-not $SkipTasks) {
        Write-MigrationLog -Message 'auditing scheduled tasks'

        foreach ($Task in (Get-ScheduledTask -ErrorAction SilentlyContinue)) {
            $Item = Get-TaskPlanItem -Task $Task -Config $Config

            if ($Item.Action -ne 'Keep') {
                $Items.Add($Item)
            }
        }
    }

    $ScanRoots = Resolve-ScanRoot -Config $Config -Override $ScanRoot
    $ReferenceDate = Get-Date

    if ($SkipDuplicates) {
        Write-MigrationLog -Level Warn -Message 'duplicate scan skipped (-SkipDuplicates)'
    }
    else {
        Write-MigrationLog -Message ('scanning {0} root(s) for duplicates' -f $ScanRoots.Count)

        $Candidates = @(Get-ScanFile -Roots $ScanRoots -DenyPatterns $Config.DenyPathPatterns `
                                    -MinBytes ([long]$Config.DuplicateFileMinBytes) `
                                    -MaxBytes ([long]$Config.DuplicateFileMaxBytes))

        Write-MigrationLog -Message ('{0} candidate files; hashing size-matched groups' -f $Candidates.Count)

        foreach ($Item in (Get-DuplicatePlanItem -Files $Candidates)) {
            $Items.Add($Item)
        }
    }

    $InstallerRoots = @($Config.InstallerRoots | ForEach-Object { Expand-MigrationPath -Path $_ })
    $InstallerFiles = @(Get-ScanFile -Roots $InstallerRoots -DenyPatterns $Config.DenyPathPatterns)
    $InstallerItems = @(Get-InstallerCachePlanItem -Files $InstallerFiles -Config $Config -ReferenceDate $ReferenceDate)

    foreach ($Item in $InstallerItems) {
        $Items.Add($Item)
    }

    # Stale files: untouched for StaleFileDays, under StaleFileRoots.  Paths
    # already proposed above are not proposed twice.
    $StaleDays = 0

    if ($Config.ContainsKey('StaleFileDays')) {
        $StaleDays = [int]$Config['StaleFileDays']
    }

    if ($StaleDays -gt 0) {
        $StaleRoots = @()

        if ($Config.ContainsKey('StaleFileRoots')) {
            $StaleRoots = @($Config['StaleFileRoots'] | ForEach-Object { Expand-MigrationPath -Path $_ })
        }

        $StaleEntries = @()

        foreach ($StaleRoot in $StaleRoots) {
            $StaleEntries += @(Get-ChildItem -LiteralPath $StaleRoot -Force -ErrorAction SilentlyContinue)
        }

        $Seen = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([System.StringComparer]::OrdinalIgnoreCase)

        foreach ($Item in $Items) {
            if (-not [string]::IsNullOrWhiteSpace([string]$Item.Path)) {
                [void]$Seen.Add([string]$Item.Path)
            }
        }

        foreach ($Item in (Get-StaleFilePlanItem -Entries $StaleEntries -Days $StaleDays -ReferenceDate $ReferenceDate)) {
            if ($Seen.Add([string]$Item.Path)) {
                $Items.Add($Item)
            }
        }
    }

    $PlanItems = $Items.ToArray()
    $Summary   = Get-PlanSummary -Items $PlanItems

    $Plan = [ordered]@{
        SchemaVersion = 1
        PlanVersion   = $Config.Version
        PlanId        = New-MigrationId -Prefix 'plan'
        GeneratedAt   = (Get-Date).ToString('o')
        Machine       = Get-MigrationMachine
        ScanRoots     = $ScanRoots
        Summary       = $Summary
        Items         = $PlanItems
    }

    $PlanPath   = Join-Path -Path $Output -ChildPath 'cleanup-plan.json'
    $ReportPath = Join-Path -Path $Output -ChildPath 'audit-report.txt'

    Write-JsonFile -Path $PlanPath -InputObject $Plan | Out-Null
    Write-AuditReport -Path $ReportPath -Plan $Plan

    Write-MigrationLog -Message ('plan: {0}' -f $PlanPath)
    Write-MigrationLog -Message ('report: {0}' -f $ReportPath)
    Write-MigrationLog -Message ('items: {0} total, {1} uninstall, {2} service, {3} task, {4} quarantine ({5:N2} GB)' -f `
            $Summary.Total, $Summary.Uninstall, $Summary.DisableService, $Summary.DisableTask, $Summary.Quarantine, ([double]$Summary.ReclaimableBytes / 1GB))

    exit 0
}
catch {
    Write-MigrationLog -Level Error -Message $_.Exception.Message
    exit 1
}
<#
.SYNOPSIS
    Read-only audit of this PC: software, services, tasks and duplicate files.

.DESCRIPTION
    Produces cleanup-plan.json and audit-report.txt.  Nothing is uninstalled,
    disabled, moved or deleted: the plan is input for 03-Build.ps1 (hardening
    on the new PC) and 05-Cleanup.ps1 (quarantine on the old PC).

.PARAMETER SkipDuplicates
    Skip the file scan and hashing pass.

.PARAMETER ScanRoot
    Override the configured scan roots.  Useful for a quick plan.

.PARAMETER SkipServices
    Skip the service audit.

.PARAMETER SkipTasks
    Skip the scheduled-task audit.

.EXAMPLE
    .\bin\01-Audit.ps1

.EXAMPLE
    .\bin\01-Audit.ps1 -SkipDuplicates -ScanRoot "$env:USERPROFILE\Downloads"

.NOTES
    Exit codes: 0 success, 1 operational failure, 2 usage error.
#>
