# Version:  0.2.0
# Updated:  2026-12-07 CST
#Requires -Version 5.1
Set-StrictMode -Version Latest

if (-not (Get-Module -Name 'Migration.Common')) {
    Import-Module -Name (Join-Path -Path $PSScriptRoot -ChildPath 'Migration.Common.psm1')
}

$script:UninstallRegistryPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)

function Get-ApplicationClassification {
    <#
    .SYNOPSIS
        Classify an application as WINDOWS, INSTALLED or UNKNOWN.

    .PARAMETER SystemComponent
        The registry SystemComponent flag ('1' means a Windows component).
    #>
    [CmdletBinding()]
    param(
        [string]$Name = '',

        [string]$Publisher = '',

        [string]$SystemComponent = ''
    )

    if ($SystemComponent -eq '1') {
        return 'WINDOWS'
    }

    if ($Publisher -match '^(Microsoft Corporation|Microsoft Windows)$' -and
        $Name -match '^(Update for|Security Update for|Hotfix|Windows Driver Package)') {
        return 'WINDOWS'
    }

    if ([string]::IsNullOrWhiteSpace($Name)) {
        return 'UNKNOWN'
    }

    return 'INSTALLED'
}

function Get-RegistryApplication {
    <#
    .SYNOPSIS
        Return one record per uninstall-registry entry with a display name.
    #>
    [CmdletBinding()]
    param()

    $Applications = [System.Collections.Generic.List[object]]::new()

    foreach ($Path in $script:UninstallRegistryPaths) {
        if (-not (Test-Path -Path $Path)) {
            continue
        }

        $Entries = Get-ItemProperty -Path $Path -ErrorAction SilentlyContinue

        foreach ($Entry in $Entries) {
            $Name = Get-ObjectPropertyValue -InputObject $Entry -Name 'DisplayName'

            if ([string]::IsNullOrWhiteSpace($Name)) {
                continue
            }

            $Publisher       = Get-ObjectPropertyValue -InputObject $Entry -Name 'Publisher'
            $SystemComponent = Get-ObjectPropertyValue -InputObject $Entry -Name 'SystemComponent'

            $Applications.Add([PSCustomObject]@{
                Name            = $Name
                Publisher       = $Publisher
                Version         = Get-ObjectPropertyValue -InputObject $Entry -Name 'DisplayVersion'
                PackageType     = 'Win32'
                PackageId       = Get-ObjectPropertyValue -InputObject $Entry -Name 'PSChildName'
                InstallLocation = Get-ObjectPropertyValue -InputObject $Entry -Name 'InstallLocation'
                UninstallString = Get-ObjectPropertyValue -InputObject $Entry -Name 'UninstallString'
                Source          = 'Registry'
                Classification  = Get-ApplicationClassification -Name $Name -Publisher $Publisher -SystemComponent $SystemComponent
            })
        }
    }

    return $Applications.ToArray()
}

function Get-AppxApplication {
    <#
    .SYNOPSIS
        Return one record per registered AppX/MSIX package.

    .DESCRIPTION
        -AllUsers needs elevation; without it the cmdlet falls back to the
        current user and logs a warning instead of failing.
    #>
    [CmdletBinding()]
    param()

    try {
        $Packages = Get-AppxPackage -AllUsers -ErrorAction Stop
    }
    catch {
        Write-MigrationLog -Level Warn -Message "-AllUsers AppX query failed ($($_.Exception.Message)); using the current user only."
        $Packages = Get-AppxPackage -ErrorAction SilentlyContinue
    }

    $Applications = [System.Collections.Generic.List[object]]::new()
    $Seen = @{}

    foreach ($Package in $Packages) {
        $Name = Get-ObjectPropertyValue -InputObject $Package -Name 'Name'

        if ([string]::IsNullOrWhiteSpace($Name) -or $Seen.ContainsKey($Name)) {
            continue
        }

        $Seen[$Name] = $true

        $Classification = 'INSTALLED'

        if ($Name -match '^(Microsoft\.Windows\.|Microsoft\.VCLibs|Microsoft\.NET\.Native)') {
            $Classification = 'WINDOWS'
        }

        $Applications.Add([PSCustomObject]@{
            Name            = $Name
            Publisher       = Get-ObjectPropertyValue -InputObject $Package -Name 'Publisher'
            Version         = Get-ObjectPropertyValue -InputObject $Package -Name 'Version'
            PackageType     = 'AppX'
            PackageId       = Get-ObjectPropertyValue -InputObject $Package -Name 'PackageFullName'
            InstallLocation = Get-ObjectPropertyValue -InputObject $Package -Name 'InstallLocation'
            UninstallString = ''
            Source          = 'Get-AppxPackage'
            Classification  = $Classification
        })
    }

    return $Applications.ToArray()
}

function Get-InstalledApplication {
    <#
    .SYNOPSIS
        Return the combined registry and AppX inventory, sorted by name.
    #>
    [CmdletBinding()]
    param()

    $Applications = @()
    $Applications += Get-RegistryApplication
    $Applications += Get-AppxApplication

    return @($Applications | Sort-Object -Property Name, PackageType -Unique)
}

function Export-WinGetPackageList {
    <#
    .SYNOPSIS
        Run `winget export` and return the outcome.

    .PARAMETER Path
        Destination JSON file.  `winget import` reads this file unchanged.

    .DESCRIPTION
        A missing winget or a failed export is reported in the returned
        object, never thrown: the registry inventory still covers the machine.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $Result = [ordered]@{
        Success      = $false
        Path         = $Path
        ExitCode     = -1
        PackageCount = 0
        Message      = ''
    }

    $Winget = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue

    if ($null -eq $Winget) {
        $Result.Message = 'winget.exe is not on PATH; winget export skipped.'
        return [PSCustomObject]$Result
    }

    $Parent = Split-Path -Path $Path -Parent

    if ($Parent -and -not (Test-Path -LiteralPath $Parent)) {
        New-Item -ItemType Directory -Path $Parent -Force | Out-Null
    }

    $Output = & $Winget.Source export --output $Path --include-versions --disable-interactivity --accept-source-agreements 2>&1
    $Result.ExitCode = $LASTEXITCODE

    if (-not (Test-Path -LiteralPath $Path)) {
        $Result.Message = ('winget export failed (exit {0}): {1}' -f $Result.ExitCode, (($Output | Out-String).Trim()))
        return [PSCustomObject]$Result
    }

    $Result.Success = $true
    $Result.Message = 'winget export completed.'

    try {
        $Export = Read-JsonFile -Path $Path

        foreach ($Source in $Export.Sources) {
            $Result.PackageCount += @($Source.Packages).Count
        }
    }
    catch {
        $Result.Message = "winget export wrote a file that could not be parsed: $($_.Exception.Message)"
    }

    return [PSCustomObject]$Result
}

Export-ModuleMember -Function @(
    'Get-ApplicationClassification'
    'Get-RegistryApplication'
    'Get-AppxApplication'
    'Get-InstalledApplication'
    'Export-WinGetPackageList'
)
<#
.SYNOPSIS
    Application inventory for the Win11 migration pipeline.

.DESCRIPTION
    Reads the uninstall registry hives and registered AppX/MSIX packages, and
    produces the winget package list consumed by 03-Build.ps1.  The winget
    table from `winget list` is deliberately not parsed: its layout is
    localized and version dependent, while `winget export` produces the exact
    file `winget import` accepts.

.NOTES
#>
