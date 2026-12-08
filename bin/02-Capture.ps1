# Version:  0.2.2
# Updated:  2026-12-07 CST
#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Vault,

    [string]$ConfigPath = '',

    [switch]$CopyTrees,

    [switch]$IncludePrivateKeys,

    [int]$RobocopyThreads = 16
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Path $PSScriptRoot -Parent

Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Common.psm1') -Force
Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Inventory.psm1') -Force

function Get-SafeName {
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )

    return ($Name -replace '[^A-Za-z0-9._-]', '_')
}

function Copy-CaptureItem {
    param(
        [Parameter(Mandatory)]
        [object]$Item,

        [Parameter(Mandatory)]
        [string]$VaultConfigPath,

        [switch]$IncludePrivateKeys
    )

    $Source = Expand-MigrationPath -Path $Item.Source
    $Target = Expand-MigrationPath -Path $Item.Target

    $Record = [ordered]@{
        Name       = [string]$Item.Name
        SourcePath = $Source
        TargetPath = $Target
        VaultPath  = ''
        Sha256     = ''
        FileCount  = 0
        IsDirectory = $false
        Patterns   = @()
        Captured   = $false
        MustCarry  = [bool]$Item.MustCarry
        Sensitive  = [bool]$Item.Sensitive
    }

    $Patterns = @()

    if ($Item.ContainsKey('Patterns')) {
        $Patterns = @($Item['Patterns'])
    }

    if (-not (Test-Path -LiteralPath $Source)) {
        Write-MigrationLog -Level Warn -Message ('not found, skipped: {0} ({1})' -f $Item.Name, $Source)
        return [PSCustomObject]$Record
    }

    $VaultPath = Join-Path -Path $VaultConfigPath -ChildPath (Get-SafeName -Name $Item.Name)
    $IsDirectory = (Get-Item -LiteralPath $Source).PSIsContainer

    if ($IsDirectory) {
        New-MigrationDirectory -Path $VaultPath | Out-Null

        foreach ($Child in (Get-ChildItem -LiteralPath $Source -Force)) {
            if ($Patterns.Count -gt 0) {
                if ($Child.PSIsContainer) {
                    continue
                }

                $Matched = $false

                foreach ($Pattern in $Patterns) {
                    if ($Child.Name -like $Pattern) {
                        $Matched = $true
                        break
                    }
                }

                if (-not $Matched) {
                    continue
                }
            }

            if (-not $IncludePrivateKeys -and (Test-MigrationPrivateKeyFile -Name $Child.Name)) {
                Write-MigrationLog -Level Warn -Message ('private key not captured (use -IncludePrivateKeys): {0}' -f $Child.FullName)
                continue
            }

            Copy-Item -LiteralPath $Child.FullName -Destination $VaultPath -Recurse -Force
        }

        $Record.IsDirectory = $true
        $Record.Patterns    = $Patterns
        $Record.FileCount = @(Get-ChildItem -LiteralPath $VaultPath -File -Recurse -Force -ErrorAction SilentlyContinue).Count
    }
    else {
        $Parent = Split-Path -Path $VaultPath -Parent
        New-MigrationDirectory -Path $Parent | Out-Null
        Copy-Item -LiteralPath $Source -Destination $VaultPath -Force
        $Record.Sha256 = Get-MigrationFileHash -Path $VaultPath
        $Record.FileCount = 1
    }

    $Record.VaultPath = $VaultPath
    $Record.Captured = $true

    if ($Record.Sensitive) {
        Write-MigrationLog -Level Warn -Message ('sensitive item captured; protect the vault: {0}' -f $Item.Name)
    }

    return [PSCustomObject]$Record
}

function Invoke-RegistryExport {
    param(
        [Parameter(Mandatory)]
        [object]$Item,

        [Parameter(Mandatory)]
        [string]$Destination
    )

    $File = Join-Path -Path $Destination -ChildPath ((Get-SafeName -Name $Item.Name) + '.reg')

    $Record = [ordered]@{
        Name      = [string]$Item.Name
        Key       = [string]$Item.Key
        VaultPath = $File
        Captured  = $false
        MustCarry = [bool]$Item.MustCarry
    }

    & reg.exe export $Item.Key $File /y | Out-Null
    $Code = $LASTEXITCODE

    if ($Code -eq 0 -and (Test-Path -LiteralPath $File)) {
        $Record.Captured = $true
        return [PSCustomObject]$Record
    }

    Write-MigrationLog -Level Warn -Message ('reg export failed ({0}) for {1}' -f $Code, $Item.Key)
    return [PSCustomObject]$Record
}

function Get-WslDistroName {
    $Wsl = Get-Command -Name 'wsl.exe' -ErrorAction SilentlyContinue

    if ($null -eq $Wsl) {
        return @()
    }

    $Raw = (& $Wsl.Source --list --quiet 2>$null | Out-String) -replace "`0", ''

    return @($Raw -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim() })
}

function Copy-FileTree {
    param(
        [Parameter(Mandatory)]
        [object]$Item,

        [Parameter(Mandatory)]
        [string]$Destination,

        [int]$Threads = 16
    )

    $Source = Expand-MigrationPath -Path $Item.Source
    $Target = Join-Path -Path $Destination -ChildPath (Get-SafeName -Name $Item.Name)

    $Record = [ordered]@{
        Name        = [string]$Item.Name
        SourcePath  = $Source
        VaultPath   = ''
        FileCount   = 0
        TotalBytes  = [long]0
        Copied      = $false
        MustCarry   = [bool]$Item.MustCarry
    }

    if (-not (Test-Path -LiteralPath $Source)) {
        Write-MigrationLog -Level Warn -Message ('tree not found, skipped: {0}' -f $Source)
        return [PSCustomObject]$Record
    }

    $Files = @(Get-ChildItem -LiteralPath $Source -File -Recurse -ErrorAction SilentlyContinue)
    $Record.FileCount  = $Files.Count
    $Record.TotalBytes = ($Files | Measure-Object -Property Length -Sum).Sum

    if (-not $CopyTrees) {
        return [PSCustomObject]$Record
    }

    Write-MigrationLog -Message ('robocopy {0} -> {1}' -f $Source, $Target)

    & robocopy.exe $Source $Target /E /Z /R:2 /W:2 /MT:$Threads /NP /NFL /NDL | Out-Null
    $Code = $LASTEXITCODE

    if ($Code -ge 8) {
        Write-MigrationLog -Level Error -Message ('robocopy failed ({0}) for {1}' -f $Code, $Source)
        return [PSCustomObject]$Record
    }

    $Copied = @(Get-ChildItem -LiteralPath $Target -File -Recurse -ErrorAction SilentlyContinue)

    $Record.VaultPath  = $Target
    $Record.FileCount  = $Copied.Count
    $Record.TotalBytes = ($Copied | Measure-Object -Property Length -Sum).Sum
    $Record.Copied     = $true

    return [PSCustomObject]$Record
}

try {
    $VaultPath = Expand-MigrationPath -Path $Vault
    $Config    = Get-MigrationConfig -Path $ConfigPath
    $Root   = Get-MigrationRoot
    $LogDir = Resolve-MigrationConfigPath -Path $Config.LogDirectory -Root $Root

    New-MigrationDirectory -Path $LogDir | Out-Null
    Initialize-MigrationLog -Path (Join-Path -Path $LogDir -ChildPath 'capture.log') | Out-Null

    $VaultConfig = Join-Path -Path $VaultPath -ChildPath 'config'
    $VaultReg    = Join-Path -Path $VaultPath -ChildPath 'registry'
    $VaultInv    = Join-Path -Path $VaultPath -ChildPath 'inventory'
    $VaultWsl    = Join-Path -Path $VaultPath -ChildPath 'wsl'
    $VaultTrees  = Join-Path -Path $VaultPath -ChildPath 'trees'
    $VaultMan    = Join-Path -Path $VaultPath -ChildPath 'manifests'

    foreach ($Directory in @($VaultConfig, $VaultReg, $VaultInv, $VaultWsl, $VaultTrees, $VaultMan)) {
        New-MigrationDirectory -Path $Directory | Out-Null
    }

    Write-MigrationLog -Message ('02-Capture {0} on {1} -> {2}' -f $Config.Version, $env:COMPUTERNAME, $VaultPath)

    # Inventory and the winget package list.
    $Applications = @(Get-InstalledApplication)
    $Applications | Export-Csv -LiteralPath (Join-Path -Path $VaultInv -ChildPath 'apps.csv') -NoTypeInformation -Encoding UTF8

    $Winget = Export-WinGetPackageList -Path (Join-Path -Path $VaultInv -ChildPath 'winget-export.json')

    if ($Winget.Success) {
        Write-MigrationLog -Message ('winget export: {0} packages' -f $Winget.PackageCount)
    }
    else {
        Write-MigrationLog -Level Warn -Message $Winget.Message
    }

    $AppRecords = [System.Collections.Generic.List[object]]::new()

    foreach ($Application in $Applications) {
        if ($Application.Classification -eq 'WINDOWS') {
            continue
        }

        $AppRecords.Add([ordered]@{
            Name        = [string]$Application.Name
            Version     = [string]$Application.Version
            PackageType = [string]$Application.PackageType
            PackageId   = [string]$Application.PackageId
        })
    }

    # Configuration files.
    Write-MigrationLog -Message 'capturing configuration files'
    $ConfigRecords = [System.Collections.Generic.List[object]]::new()

    foreach ($Item in $Config.ConfigFiles) {
        $ConfigRecords.Add((Copy-CaptureItem -Item $Item -VaultConfigPath $VaultConfig -IncludePrivateKeys:$IncludePrivateKeys))
    }

    # Registry keys.
    Write-MigrationLog -Message 'exporting registry keys'
    $RegistryRecords = [System.Collections.Generic.List[object]]::new()

    foreach ($Item in $Config.RegistryKeys) {
        $RegistryRecords.Add((Invoke-RegistryExport -Item $Item -Destination $VaultReg))
    }

    # WSL distros: recorded, not exported.
    $WslDistros = Get-WslDistroName
    $WslRecords = [System.Collections.Generic.List[object]]::new()

    foreach ($Distro in $WslDistros) {
        $WslRecords.Add([ordered]@{
            Name          = $Distro
            Exported      = $false
            ExportCommand = ('wsl --export "{0}" "{1}"' -f $Distro, (Join-Path -Path $VaultWsl -ChildPath ($Distro + '.tar')))
        })
    }

    if ($WslRecords.Count -gt 0) {
        $WslRecords | ForEach-Object { $_.ExportCommand } |
            Set-Content -LiteralPath (Join-Path -Path $VaultWsl -ChildPath 'export-commands.txt') -Encoding UTF8
    }

    # Personal trees.
    Write-MigrationLog -Message ('capturing file trees (copy: {0})' -f [bool]$CopyTrees)
    $TreeRecords = [System.Collections.Generic.List[object]]::new()

    foreach ($Item in $Config.FileTrees) {
        $TreeRecords.Add((Copy-FileTree -Item $Item -Destination $VaultTrees -Threads $RobocopyThreads))
    }

    $Manifest = [ordered]@{
        SchemaVersion = 1
        PlanVersion   = $Config.Version
        CaptureId     = New-MigrationId -Prefix 'capture'
        GeneratedAt   = (Get-Date).ToString('o')
        Machine       = Get-MigrationMachine
        Vault         = $VaultPath
        Apps          = $AppRecords.ToArray()
        ConfigFiles   = $ConfigRecords.ToArray()
        RegistryKeys  = $RegistryRecords.ToArray()
        WslDistros    = $WslRecords.ToArray()
        FileTrees     = $TreeRecords.ToArray()
    }

    $ManifestPath = Join-Path -Path $VaultMan -ChildPath 'capture-manifest.json'
    Write-JsonFile -Path $ManifestPath -InputObject $Manifest | Out-Null

    $CapturedConfig = @($ConfigRecords | Where-Object { $_.Captured }).Count
    $CapturedReg    = @($RegistryRecords | Where-Object { $_.Captured }).Count
    $CopiedTrees    = @($TreeRecords | Where-Object { $_.Copied }).Count

    Write-MigrationLog -Message ('manifest: {0}' -f $ManifestPath)
    Write-MigrationLog -Message ('config files: {0}/{1}; registry keys: {2}/{3}; trees copied: {4}/{5}' -f `
            $CapturedConfig, $ConfigRecords.Count, $CapturedReg, $RegistryRecords.Count, $CopiedTrees, $TreeRecords.Count)

    if ($WslRecords.Count -gt 0) {
        Write-MigrationLog -Level Warn -Message ('WSL distros recorded but not exported; run the commands in {0}' -f (Join-Path -Path $VaultWsl -ChildPath 'export-commands.txt'))
    }

    exit 0
}
catch {
    Write-MigrationLog -Level Error -Message $_.Exception.Message
    exit 1
}
<#
.SYNOPSIS
    Capture the reproducible parts of this PC into a vault.

.DESCRIPTION
    Writes capture-manifest.json and copies configuration, registry exports,
    the winget package list and (optionally) personal trees into the vault.
    The manifest is the contract used by 04-Verify.ps1 and the gate that
    05-Cleanup.ps1 requires.

    WSL distros are recorded, not exported: `wsl --export` writes a multi-GB
    archive and is left to the operator.  The exact commands are written to
    wsl\export-commands.txt.

.PARAMETER Vault
    Destination root.  Must be absolute; an external drive is recommended.

.PARAMETER CopyTrees
    Robocopy the configured FileTrees into the vault.  Without this switch
    the trees are recorded only and 04-Verify.ps1 reports them as Skipped.

.PARAMETER IncludePrivateKeys
    Also capture SSH private keys (id_rsa, id_dsa, id_ecdsa, id_ed25519).
    They are skipped by default so an unencrypted vault never holds them.

.EXAMPLE
    .\bin\02-Capture.ps1 -Vault E:\MigrationVault

.EXAMPLE
    .\bin\02-Capture.ps1 -Vault E:\MigrationVault -CopyTrees

.NOTES
    Exit codes: 0 success, 1 operational failure, 2 usage error.
#>
