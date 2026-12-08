# Version:  0.2.3
# Updated:  2026-12-07 CST
#Requires -Version 5.1
Set-StrictMode -Version Latest

if (-not (Get-Module -Name 'Migration.Common')) {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'Migration.Common.psm1')
}

function New-CleanupPlanItem {
    <#
    .SYNOPSIS
        Build one plan item with a stable property order.

    .PARAMETER Action
        Keep, Uninstall, DisableService, DisableTask or Quarantine.

    .PARAMETER Restore
        Human-readable instruction that undoes the action.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Category,

        [Parameter(Mandatory)]
        [ValidateSet('Keep', 'Uninstall', 'DisableService', 'DisableTask', 'Quarantine')]
        [string]$Action,

        [Parameter(Mandatory)]
        [ValidateSet('None', 'Low', 'Medium', 'Manual')]
        [string]$Risk,

        [Parameter(Mandatory)]
        [string]$Name,

        [string]$Path = '',
        [string]$Identifier = '',
        [string]$Evidence = '',
        [string]$Restore = '',
        [long]$SizeBytes = 0
    )

    return [ordered]@{
        Category   = $Category
        Action     = $Action
        Risk       = $Risk
        Name       = $Name
        Identifier = $Identifier
        Path       = $Path
        SizeBytes  = $SizeBytes
        Evidence   = $Evidence
        Restore    = $Restore
    }
}

function Get-ApplicationPlanItem {
    <#
    .SYNOPSIS
        Decide Keep or Uninstall for one application.

    .PARAMETER Application
        Record from Get-InstalledApplication.

    .PARAMETER Config
        Loaded Migration.config.psd1.

    .DESCRIPTION
        AppDenyList is evaluated first so a substring-style rule can never
        match a protected tool; AppRules then compare an exact Match or a
        wildcard Pattern.  Unmatched applications are Keep.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Application,

        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $Name = [string]$Application.Name

    foreach ($Denied in $Config.AppDenyList) {
        if ($Name -like $Denied) {
            return New-CleanupPlanItem -Category 'Application' -Action 'Keep' -Risk 'None' `
                -Name $Name -Identifier ([string]$Application.PackageId) `
                -Evidence "Protected by AppDenyList entry '$Denied'."
        }
    }

    foreach ($Rule in $Config.AppRules) {
        if ($Rule.PackageType -ne $Application.PackageType) {
            continue
        }

        $Matched = $false

        if ($Rule.ContainsKey('Match') -and $Name -eq [string]$Rule.Match) {
            $Matched = $true
        }

        if (-not $Matched -and $Rule.ContainsKey('Pattern') -and $Name -like [string]$Rule.Pattern) {
            $Matched = $true
        }

        if (-not $Matched) {
            continue
        }

        $Restore = 'Reinstall the package or restore it from the vault.'

        if ($Application.PackageType -eq 'AppX') {
            $Restore = "Reinstall from the Store, or: Add-AppxPackage -Register '$($Application.InstallLocation)\AppxManifest.xml'"
        }
        elseif (-not [string]::IsNullOrWhiteSpace([string]$Application.UninstallString)) {
            $Restore = 'Reinstall from the vendor installer (see the manual install list).'
        }

        return New-CleanupPlanItem -Category 'Application' -Action ([string]$Rule.Action) -Risk ([string]$Rule.Risk) `
            -Name $Name -Identifier ([string]$Application.PackageId) `
            -Evidence ([string]$Rule.Reason) -Restore $Restore
    }

    return New-CleanupPlanItem -Category 'Application' -Action 'Keep' -Risk 'None' `
        -Name $Name -Identifier ([string]$Application.PackageId) `
        -Evidence 'No rule matched; keep by default.'
}

function Get-ServicePlanItem {
    <#
    .SYNOPSIS
        Decide Keep or DisableService for one Windows service.

    .PARAMETER Service
        Object with Name, DisplayName, Status and StartType.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Service,

        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $Name = [string]$Service.Name

    if (-not $Config.ServiceRules.ContainsKey($Name)) {
        return New-CleanupPlanItem -Category 'Service' -Action 'Keep' -Risk 'None' `
            -Name $Name -Evidence 'No service rule matched.'
    }

    $Rule = $Config.ServiceRules[$Name]

    if ([string]$Service.StartType -eq 'Disabled') {
        return New-CleanupPlanItem -Category 'Service' -Action 'Keep' -Risk 'None' `
            -Name $Name -Evidence 'Already disabled.'
    }

    return New-CleanupPlanItem -Category 'Service' -Action 'DisableService' -Risk ([string]$Rule.Risk) `
        -Name $Name -Identifier ([string]$Service.DisplayName) `
        -Evidence ([string]$Rule.Reason) `
        -Restore ("Set-Service -Name '{0}' -StartupType '{1}'" -f $Name, [string]$Service.StartType)
}

function Get-TaskPlanItem {
    <#
    .SYNOPSIS
        Decide Keep or DisableTask for one scheduled task.

    .PARAMETER Task
        Object with TaskName, TaskPath and State.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Task,

        [Parameter(Mandatory)]
        [hashtable]$Config
    )

    $Name = [string]$Task.TaskName

    if ([string]$Task.State -eq 'Disabled') {
        return New-CleanupPlanItem -Category 'Task' -Action 'Keep' -Risk 'None' `
            -Name $Name -Identifier ([string]$Task.TaskPath) -Evidence 'Already disabled.'
    }

    foreach ($Rule in $Config.TaskRules) {
        if ($Name -like [string]$Rule.Pattern) {
            return New-CleanupPlanItem -Category 'Task' -Action 'DisableTask' -Risk ([string]$Rule.Risk) `
                -Name $Name -Identifier ([string]$Task.TaskPath) `
                -Evidence ([string]$Rule.Reason) `
                -Restore ("Enable-ScheduledTask -TaskName '{0}' -TaskPath '{1}'" -f $Name, [string]$Task.TaskPath)
        }
    }

    return New-CleanupPlanItem -Category 'Task' -Action 'Keep' -Risk 'None' `
        -Name $Name -Identifier ([string]$Task.TaskPath) -Evidence 'No task rule matched.'
}

function Get-ScanFile {
    <#
    .SYNOPSIS
        Enumerate candidate files under the configured roots.

    .PARAMETER Roots
        Absolute scan roots.

    .PARAMETER DenyPatterns
        DenyPathPatterns from the config.

    .PARAMETER MinBytes
        Lower size bound; smaller files are excluded.

    .PARAMETER MaxBytes
        Upper size bound.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$Roots,

        [Parameter(Mandatory)]
        [string[]]$DenyPatterns,

        [long]$MinBytes = 0,

        [long]$MaxBytes = [long]::MaxValue
    )

    $Files = [System.Collections.Generic.List[object]]::new()

    foreach ($Root in $Roots) {
        if (-not (Test-Path -LiteralPath $Root)) {
            Write-MigrationLog -Level Warn -Message "scan root not found, skipped: $Root"
            continue
        }

        $Candidates = Get-ChildItem -LiteralPath $Root -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Length -ge $MinBytes -and
                $_.Length -le $MaxBytes -and
                -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
                -not ($_.Attributes -band [IO.FileAttributes]::Offline) -and
                -not (Test-MigrationPathDenied -Path $_.FullName -Patterns $DenyPatterns)
            }

        foreach ($Candidate in $Candidates) {
            $Files.Add($Candidate)
        }
    }

    return $Files.ToArray()
}

function Get-DuplicatePlanItem {
    <#
    .SYNOPSIS
        Propose quarantine for byte-identical copies, keeping one original.

    .PARAMETER Files
        FileInfo objects, normally from Get-ScanFile.

    .DESCRIPTION
        Files are grouped by length first; only size-matched candidates are
        hashed.  Within a hash group the oldest file is the original and the
        rest become Quarantine items.  A file is never proposed when its
        original lives under a denied path, because denied paths are excluded
        before this function runs.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Files
    )

    $Items = [System.Collections.Generic.List[object]]::new()

    if ($null -eq $Files -or $Files.Count -eq 0) {
        return $Items.ToArray()
    }

    $SizeGroups = $Files | Group-Object -Property Length | Where-Object { $_.Count -gt 1 }

    foreach ($SizeGroup in $SizeGroups) {
        $Hashed = [System.Collections.Generic.List[object]]::new()

        foreach ($File in $SizeGroup.Group) {
            try {
                $Hash = Get-MigrationFileHash -Path $File.FullName
            }
            catch {
                Write-MigrationLog -Level Warn -Message "cannot hash $($File.FullName): $($_.Exception.Message)"
                continue
            }

            $Hashed.Add([PSCustomObject]@{
                Hash = $Hash
                File = $File
            })
        }

        $HashGroups = $Hashed | Group-Object -Property Hash | Where-Object { $_.Count -gt 1 }

        foreach ($HashGroup in $HashGroups) {
            $Sorted = @($HashGroup.Group | Sort-Object -Property @{ Expression = { $_.File.LastWriteTime } }, @{ Expression = { $_.File.FullName } })
            $Original = $Sorted[0]

            for ($Index = 1; $Index -lt $Sorted.Count; $Index++) {
                $Duplicate = $Sorted[$Index]

                $Items.Add((New-CleanupPlanItem -Category 'DuplicateFile' -Action 'Quarantine' -Risk 'Medium' `
                            -Name $Duplicate.File.Name -Path $Duplicate.File.FullName -SizeBytes $Duplicate.File.Length `
                            -Evidence ("SHA256 {0} is identical to {1}" -f $Duplicate.Hash, $Original.File.FullName) `
                            -Restore 'Restore-Quarantine.ps1 in the quarantine run folder.'))
            }
        }
    }

    return $Items.ToArray()
}

function Get-InstallerCachePlanItem {
    <#
    .SYNOPSIS
        Propose quarantine for old installers that can be re-downloaded.

    .PARAMETER ReferenceDate
        "Now" for the age comparison.  Supplied so tests are deterministic.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Files,

        [Parameter(Mandatory)]
        [hashtable]$Config,

        [Parameter(Mandatory)]
        [datetime]$ReferenceDate
    )

    $Items = [System.Collections.Generic.List[object]]::new()

    if ($null -eq $Files -or $Files.Count -eq 0) {
        return $Items.ToArray()
    }

    $Cutoff = $ReferenceDate.AddDays(-1 * [int]$Config.InstallerMinAgeDays)

    foreach ($File in $Files) {
        if ($Config.InstallerExtensions -notcontains $File.Extension.ToLowerInvariant()) {
            continue
        }

        if ($File.LastWriteTime -ge $Cutoff) {
            continue
        }

        $AgeDays = [int]($ReferenceDate - $File.LastWriteTime).TotalDays

        $Items.Add((New-CleanupPlanItem -Category 'InstallerCache' -Action 'Quarantine' -Risk 'Low' `
                    -Name $File.Name -Path $File.FullName -SizeBytes $File.Length `
                    -Evidence ("Installer/archive {0} days old; re-downloadable." -f $AgeDays) `
                    -Restore 'Restore-Quarantine.ps1 in the quarantine run folder.'))
    }

    return $Items.ToArray()
}

function Get-StaleFilePlanItem {
    <#
    .SYNOPSIS
        Propose quarantine for files that have not been written for a long time.

    .PARAMETER Entries
        Top-level files and folders from a stale root.  A folder is proposed as
        one item, and only when its newest file is older than the threshold, so
        a tree is never split and never taken while it is still in use.

    .PARAMETER Days
        Age threshold in days.  Zero disables the rule.

    .PARAMETER ReferenceDate
        "Now" for the age comparison.  Supplied so tests are deterministic.

    .DESCRIPTION
        Uses last-write time, not last-access: Windows disables access-time
        updates on most installs, so an access-based rule would flag files that
        are in daily use.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Entries,

        [Parameter(Mandatory)]
        [int]$Days,

        [Parameter(Mandatory)]
        [datetime]$ReferenceDate
    )

    $Items = [System.Collections.Generic.List[object]]::new()

    if ($Days -le 0 -or $null -eq $Entries -or $Entries.Count -eq 0) {
        return $Items.ToArray()
    }

    $Cutoff = $ReferenceDate.AddDays(-1 * $Days)

    foreach ($Entry in $Entries) {
        $Newest = $Entry.LastWriteTime
        $Size   = [long]0

        if ($Entry -is [System.IO.DirectoryInfo]) {
            $Children = @(Get-ChildItem -LiteralPath $Entry.FullName -File -Recurse -Force -ErrorAction SilentlyContinue)
            $Size = [long](($Children | Measure-Object -Property Length -Sum).Sum)

            if ($Children.Count -gt 0) {
                $Newest = [datetime]($Children | Measure-Object -Property LastWriteTime -Maximum).Maximum
            }
        }
        else {
            $Size = [long]$Entry.Length
        }

        if ($Newest -ge $Cutoff) {
            continue
        }

        $AgeDays = [int]($ReferenceDate - $Newest).TotalDays

        $Items.Add((New-CleanupPlanItem -Category 'StaleFile' -Action 'Quarantine' -Risk 'Manual' `
                    -Name $Entry.Name -Path $Entry.FullName -SizeBytes $Size `
                    -Evidence ("Not written for {0} days (threshold {1})." -f $AgeDays, $Days) `
                    -Restore 'Restore-Quarantine.ps1 in the quarantine run folder.'))
    }

    return $Items.ToArray()
}

function Test-CleanupGate {
    <#
    .SYNOPSIS
        Decide whether cleanup may proceed for a plan.

    .PARAMETER VerifyReport
        Object produced by bin/04-Verify.ps1.

    .PARAMETER Plan
        Object produced by bin/01-Audit.ps1.

    .DESCRIPTION
        Verification runs on the new PC and cleanup on the old one, so the
        computer names are expected to differ.  What must match is the plan
        identity and the fact that every MustCarry item was verified.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$VerifyReport,

        [Parameter(Mandatory)]
        [object]$Plan
    )

    if (-not [bool]$VerifyReport.GatePassed) {
        return [ordered]@{
            Passed = $false
            Reason = 'Verification gate did not pass; see verify-report.json.'
        }
    }

    if ([string]::IsNullOrWhiteSpace([string]$VerifyReport.PlanId)) {
        return [ordered]@{
            Passed = $false
            Reason = 'Verify report has no PlanId; re-run 04-Verify.ps1 with -Plan.'
        }
    }

    if ([string]$VerifyReport.PlanId -ne [string]$Plan.PlanId) {
        return [ordered]@{
            Passed = $false
            Reason = ("Verify report belongs to plan '{0}', not '{1}'." -f $VerifyReport.PlanId, $Plan.PlanId)
        }
    }

    return [ordered]@{
        Passed = $true
        Reason = 'All required items verified.'
    }
}

function Get-QuarantineRelativePath {
    <#
    .SYNOPSIS
        Map an absolute path to a path relative to its drive root.

    .PARAMETER Path
        Absolute path, for example C:\Users\Mike\Downloads\a.iso.

    .DESCRIPTION
        Returns C\Users\Mike\Downloads\a.iso so a quarantine folder can hold
        paths from several drives without collisions.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $Full  = [System.IO.Path]::GetFullPath($Path)
    $Root  = [System.IO.Path]::GetPathRoot($Full)
    $Drive = $Root.TrimEnd('\').TrimEnd(':')
    $Rest  = $Full.Substring($Root.Length).TrimStart('\')

    return (Join-Path -Path $Drive -ChildPath $Rest)
}

function Test-QuarantinePathSafe {
    <#
    .SYNOPSIS
        Check that a path may be quarantined by this pipeline.

    .PARAMETER Roots
        Configured ScanRoots and InstallerRoots.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string[]]$Roots,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$DenyPatterns
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $false
    }

    if (Test-MigrationPathDenied -Path $Path -Patterns $DenyPatterns) {
        return $false
    }

    return (Test-MigrationPathUnderRoot -Path $Path -Roots $Roots)
}

Export-ModuleMember -Function @(
    'New-CleanupPlanItem'
    'Get-ApplicationPlanItem'
    'Get-ServicePlanItem'
    'Get-TaskPlanItem'
    'Get-ScanFile'
    'Get-DuplicatePlanItem'
    'Get-InstallerCachePlanItem'
    'Get-StaleFilePlanItem'
    'Test-CleanupGate'
    'Get-QuarantineRelativePath'
    'Test-QuarantinePathSafe'
)
<#
.SYNOPSIS
    Cleanup-plan rules and duplicate detection for the Win11 migration.

.DESCRIPTION
    Turns raw inventory/scan data into plan items.  Every item states an
    Action (Keep, Uninstall, DisableService, DisableTask, Quarantine), a Risk
    and the evidence behind it.  Nothing here deletes or moves anything; the
    only consumer that acts is bin/05-Cleanup.ps1, and only after 04-Verify
    has cleared the gate.

    Folder-level duplicate detection is intentionally absent: comparing leaf
    name plus file count plus byte size flags unrelated directories (for
    example the Windows Kits contract folders) as duplicates.

.NOTES
#>
