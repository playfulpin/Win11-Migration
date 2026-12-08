# Version:  0.2.3
# Updated:  2026-12-07 CST
#Requires -Version 5.1
Set-StrictMode -Version Latest

$script:LogPath       = $null
$script:DebugEnabled  = ($env:MIGRATION_DEBUG -eq '1')

# -----------------------------------------------------------------------------
# Logging
# -----------------------------------------------------------------------------

function Initialize-MigrationLog {
    <#
    .SYNOPSIS
        Start an append-only run log.

    .PARAMETER Path
        Log file path.  Parent directories are created when missing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $Parent = Split-Path -Path $Path -Parent

    if ($Parent -and -not (Test-Path -LiteralPath $Parent)) {
        New-Item -ItemType Directory -Path $Parent -Force | Out-Null
    }

    $script:LogPath = $Path
    Add-Content -LiteralPath $Path -Value ('--- {0} [{1}] ---' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $env:COMPUTERNAME) -Encoding UTF8
    return $Path
}

function Write-MigrationLog {
    <#
    .SYNOPSIS
        Write a leveled log line to the console and the run log.

    .PARAMETER Message
        Text to record.  No formatting is applied by the caller.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet('Debug', 'Info', 'Warn', 'Error')]
        [string]$Level = 'Info'
    )

    if ($Level -eq 'Debug' -and -not $script:DebugEnabled) {
        return
    }

    $Stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $Line  = '{0} [{1}] {2}' -f $Stamp, $Level.ToUpperInvariant(), $Message

    if ($script:LogPath) {
        Add-Content -LiteralPath $script:LogPath -Value $Line -Encoding UTF8
    }

    switch ($Level) {
        'Debug' { Write-Host $Line -ForegroundColor DarkGray }
        'Info'  { Write-Host $Line -ForegroundColor Cyan }
        'Warn'  { Write-Host $Line -ForegroundColor Yellow }
        'Error' { Write-Host $Line -ForegroundColor Red }
    }
}

# -----------------------------------------------------------------------------
# Paths and configuration
# -----------------------------------------------------------------------------

function Get-MigrationRoot {
    <#
    .SYNOPSIS
        Return the project root (the directory containing lib/).
    #>
    [CmdletBinding()]
    param()

    return (Split-Path -Path $PSScriptRoot -Parent)
}

function Expand-MigrationPath {
    <#
    .SYNOPSIS
        Expand %VARIABLES% and return an absolute path.

    .PARAMETER Path
        Path that may contain percent-encoded environment variables.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $Expanded = [Environment]::ExpandEnvironmentVariables($Path)

    if ([string]::IsNullOrWhiteSpace($Expanded)) {
        throw "Path '$Path' expanded to an empty string."
    }

    if (-not [System.IO.Path]::IsPathRooted($Expanded)) {
        $Expanded = Join-Path -Path (Get-Location).Path -ChildPath $Expanded
    }

    return [System.IO.Path]::GetFullPath($Expanded)
}

function Resolve-MigrationConfigPath {
    <#
    .SYNOPSIS
        Resolve a config path to an absolute path.

    .DESCRIPTION
        Relative values are resolved against the project root, not the
        caller's working directory, and %VARIABLES% are expanded.  A config
        value such as 'logs' and one such as '%TEMP%\logs' both work.

    .PARAMETER Root
        Project root used for relative values.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Root
    )

    $Expanded = [Environment]::ExpandEnvironmentVariables($Path)

    if ([string]::IsNullOrWhiteSpace($Expanded)) {
        throw "Configuration path '$Path' expanded to an empty string."
    }

    if ([System.IO.Path]::IsPathRooted($Expanded)) {
        return [System.IO.Path]::GetFullPath($Expanded)
    }

    return [System.IO.Path]::GetFullPath((Join-Path -Path $Root -ChildPath $Expanded))
}

function Get-MigrationConfig {
    <#
    .SYNOPSIS
        Load and validate Migration.config.psd1.

    .PARAMETER Path
        Config file path.  Defaults to <project root>\Migration.config.psd1.

    .DESCRIPTION
        Throws when a required key is missing so that a broken config never
        causes a script to run with silent defaults.
    #>
    [CmdletBinding()]
    param(
        [string]$Path = ''
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        $Path = Join-Path -Path (Get-MigrationRoot) -ChildPath 'Migration.config.psd1'
    }

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Configuration file not found: $Path"
    }

    $Config = Import-PowerShellDataFile -Path $Path

    $Required = @(
        'Version'
        'OutputDirectory'
        'LogDirectory'
        'ScanRoots'
        'DenyPathPatterns'
        'AppRules'
        'AppDenyList'
        'ServiceRules'
        'TaskRules'
        'ConfigFiles'
        'RegistryKeys'
        'FileTrees'
        'RetentionDays'
    )

    foreach ($Key in $Required) {
        if (-not $Config.ContainsKey($Key)) {
            throw "Configuration '$Path' is missing required key '$Key'."
        }
    }

    return $Config
}

function New-MigrationDirectory {
    <#
    .SYNOPSIS
        Create a directory when it does not exist.

    .PARAMETER Path
        Directory to create.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }

    return $Path
}

# -----------------------------------------------------------------------------
# JSON
# -----------------------------------------------------------------------------

function Write-JsonFile {
    <#
    .SYNOPSIS
        Write an object as UTF-8 JSON without a BOM.

    .PARAMETER InputObject
        Object to serialize.

    .PARAMETER Depth
        Serialization depth; plans and manifests are nested four levels.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [object]$InputObject,

        [int]$Depth = 12
    )

    $Parent = Split-Path -Path $Path -Parent

    if ($Parent -and -not (Test-Path -LiteralPath $Parent)) {
        New-Item -ItemType Directory -Path $Parent -Force | Out-Null
    }

    $Json = $InputObject | ConvertTo-Json -Depth $Depth
    $Utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false

    [System.IO.File]::WriteAllText($Path, $Json + [Environment]::NewLine, $Utf8NoBom)
    return $Path
}

function Read-JsonFile {
    <#
    .SYNOPSIS
        Read a UTF-8 JSON file into an object.

    .PARAMETER Path
        File to read (BOM tolerated).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "JSON file not found: $Path"
    }

    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

# -----------------------------------------------------------------------------
# Identity, hashing and naming
# -----------------------------------------------------------------------------

function Get-MigrationMachine {
    <#
    .SYNOPSIS
        Return the identity recorded in plans, manifests and reports.
    #>
    [CmdletBinding()]
    param()

    return [ordered]@{
        ComputerName = $env:COMPUTERNAME
        UserName     = $env:USERNAME
        Domain       = $env:USERDOMAIN
    }
}

function Get-MigrationFileHash {
    <#
    .SYNOPSIS
        Return the SHA256 hash of a file.

    .PARAMETER Path
        File to hash.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
}

function New-MigrationId {
    <#
    .SYNOPSIS
        Create a timestamped identifier such as plan-20261207-171500.

    .PARAMETER Prefix
        Short noun describing the artefact.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Prefix
    )

    return ('{0}-{1}' -f $Prefix, (Get-Date).ToString('yyyyMMdd-HHmmss'))
}

# -----------------------------------------------------------------------------
# Safety
# -----------------------------------------------------------------------------

function Test-MigrationPrivateKeyFile {
    <#
    .SYNOPSIS
        Return $true for an SSH private key file name.

    .DESCRIPTION
        Capture copies .ssh by default but must not put private keys on an
        unencrypted external drive unless the operator asks for it.

    .PARAMETER Name
        File name such as id_ed25519 or id_rsa.pub.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )

    if ($Name -notmatch '^id_') {
        return $false
    }

    return ($Name -notmatch '\.pub$')
}

function Test-MigrationPathDenied {
    <#
    .SYNOPSIS
        Return $true when a path matches a deny pattern.

    .PARAMETER Patterns
        Regular expressions from DenyPathPatterns.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]]$Patterns
    )

    foreach ($Pattern in $Patterns) {
        if ($Path -match $Pattern) {
            return $true
        }
    }

    return $false
}

function Test-MigrationPathUnderRoot {
    <#
    .SYNOPSIS
        Return $true when a path is inside one of the supplied roots.

    .PARAMETER Roots
        Absolute directory paths.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string[]]$Roots
    )

    $Full = [System.IO.Path]::GetFullPath($Path)

    foreach ($Root in $Roots) {
        if ([string]::IsNullOrWhiteSpace($Root)) {
            continue
        }

        $RootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'

        if ($Full.StartsWith($RootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function Get-ObjectPropertyValue {
    <#
    .SYNOPSIS
        Read a property safely under Set-StrictMode.

    .DESCRIPTION
        Registry entries and AppX packages do not always expose every
        property, and strict mode turns a missing property into a terminating
        error.

    .PARAMETER Name
        Property name.
    #>
    [CmdletBinding()]
    param(
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if ($null -eq $InputObject) {
        return ''
    }

    $Property = $InputObject.PSObject.Properties[$Name]

    if ($null -eq $Property -or $null -eq $Property.Value) {
        return ''
    }

    return [string]$Property.Value
}

Export-ModuleMember -Function @(
    'Initialize-MigrationLog'
    'Write-MigrationLog'
    'Get-MigrationRoot'
    'Expand-MigrationPath'
    'Get-MigrationConfig'
    'Resolve-MigrationConfigPath'
    'New-MigrationDirectory'
    'Write-JsonFile'
    'Read-JsonFile'
    'Get-MigrationMachine'
    'Get-MigrationFileHash'
    'New-MigrationId'
    'Test-MigrationPrivateKeyFile'
    'Test-MigrationPathDenied'
    'Test-MigrationPathUnderRoot'
    'Get-ObjectPropertyValue'
)
<#
.SYNOPSIS
    Shared helpers for the Win11 migration pipeline.

.DESCRIPTION
    Configuration loading, logging, JSON persistence, machine identity, path
    expansion and path-safety checks.  Every bin/ script imports this module.

.NOTES
#>
