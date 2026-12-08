# Version:  0.2.3
# Updated:  2026-12-07 CST
#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$Detailed
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Path $PSScriptRoot -Parent

Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Common.psm1') -Force
Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Inventory.psm1') -Force
Import-Module -Name (Join-Path -Path $ProjectRoot -ChildPath 'lib\Migration.Plan.psm1') -Force

$script:Passed = 0
$script:Failed = 0
$script:ShowPass = [bool]$Detailed
$script:Failures = [System.Collections.Generic.List[string]]::new()

function Assert-Equal {
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$Expected,

        [Parameter(Mandatory)]
        [AllowNull()]
        [object]$Actual,

        [string]$Because = ''
    )

    if ($Expected -ne $Actual) {
        throw ('expected "{0}" but got "{1}" {2}' -f $Expected, $Actual, $Because)
    }
}

function Assert-True {
    param(
        [Parameter(Mandatory)]
        [bool]$Condition,

        [string]$Because = ''
    )

    if (-not $Condition) {
        throw ('expected true {0}' -f $Because)
    }
}

function Assert-False {
    param(
        [Parameter(Mandatory)]
        [bool]$Condition,

        [string]$Because = ''
    )

    if ($Condition) {
        throw ('expected false {0}' -f $Because)
    }
}

function Test-Case {
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [scriptblock]$Body
    )

    try {
        & $Body
        $script:Passed++

        if ($script:ShowPass) {
            Write-Host ("PASS {0}" -f $Name) -ForegroundColor Green
        }
    }
    catch {
        $script:Failed++
        $script:Failures.Add(('{0}: {1}' -f $Name, $_.Exception.Message))
        Write-Host ("FAIL {0}: {1}" -f $Name, $_.Exception.Message) -ForegroundColor Red
    }
}

$TempRoot = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('migration-tests-' + [guid]::NewGuid().ToString('N'))
$Config = Get-MigrationConfig

try {
    New-MigrationDirectory -Path $TempRoot | Out-Null

    # -------------------------------------------------------------------------
    # Configuration
    # -------------------------------------------------------------------------

    Test-Case -Name 'config version is 0.2.3' -Body {
        Assert-Equal -Expected '0.2.3' -Actual $Config.Version
    }

    Test-Case -Name 'config exposes every required section' -Body {
        foreach ($Key in @('AppRules', 'AppDenyList', 'ServiceRules', 'TaskRules', 'ConfigFiles', 'FileTrees')) {
            Assert-True -Condition $Config.ContainsKey($Key) -Because "for key $Key"
        }
    }

    # -------------------------------------------------------------------------
    # Application rules
    # -------------------------------------------------------------------------

    Test-Case -Name 'GitHub Copilot is protected by the deny list' -Body {
        $Item = Get-ApplicationPlanItem -Application ([PSCustomObject]@{ Name = 'GitHub Copilot'; PackageId = 'x'; PackageType = 'Win32'; UninstallString = ''; InstallLocation = '' }) -Config $Config
        Assert-Equal -Expected 'Keep' -Actual $Item.Action
    }

    Test-Case -Name 'Microsoft.Copilot is proposed for uninstall' -Body {
        $Item = Get-ApplicationPlanItem -Application ([PSCustomObject]@{ Name = 'Microsoft.Copilot'; PackageId = 'x'; PackageType = 'AppX'; UninstallString = ''; InstallLocation = '' }) -Config $Config
        Assert-Equal -Expected 'Uninstall' -Actual $Item.Action
        Assert-Equal -Expected 'Medium' -Actual $Item.Risk
    }

    Test-Case -Name 'known AppX bloatware is proposed for uninstall' -Body {
        $Item = Get-ApplicationPlanItem -Application ([PSCustomObject]@{ Name = 'Microsoft.Xbox.TCUI'; PackageId = 'x'; PackageType = 'AppX'; UninstallString = ''; InstallLocation = '' }) -Config $Config
        Assert-Equal -Expected 'Uninstall' -Actual $Item.Action
        Assert-Equal -Expected 'Low' -Actual $Item.Risk
    }

    Test-Case -Name 'unmatched application is kept' -Body {
        $Item = Get-ApplicationPlanItem -Application ([PSCustomObject]@{ Name = 'Some Vendor Toolbar 3'; PackageId = 'x'; PackageType = 'Win32'; UninstallString = ''; InstallLocation = '' }) -Config $Config
        Assert-Equal -Expected 'Keep' -Actual $Item.Action
        Assert-Equal -Expected 'None' -Actual $Item.Risk
    }

    Test-Case -Name 'plan item carries no Remove boolean' -Body {
        $Item = New-CleanupPlanItem -Category 'Application' -Action 'Keep' -Risk 'None' -Name 'x'
        Assert-False -Condition $Item.Contains('Remove') -Because 'the old Remove flag was replaced by Action'
    }

    # -------------------------------------------------------------------------
    # Path safety
    # -------------------------------------------------------------------------

    Test-Case -Name 'Windows Kits paths are denied' -Body {
        $Path = 'C:\Users\Mike\Downloads\Windows Kits\10\Assessment and Deployment Kit\x.dll'
        Assert-True -Condition (Test-MigrationPathDenied -Path $Path -Patterns $Config.DenyPathPatterns)
    }

    Test-Case -Name 'ordinary download paths are allowed' -Body {
        $Path = 'C:\Users\Mike\Downloads\archive.zip'
        Assert-False -Condition (Test-MigrationPathDenied -Path $Path -Patterns $Config.DenyPathPatterns)
    }

    Test-Case -Name 'repository paths under .git are denied' -Body {
        $Path = 'C:\git_root\Win11-Migration\.git\objects\ab\cdef'
        Assert-True -Condition (Test-MigrationPathDenied -Path $Path -Patterns $Config.DenyPathPatterns)
    }

    Test-Case -Name 'path-under-root is prefix aware' -Body {
        Assert-True -Condition (Test-MigrationPathUnderRoot -Path 'C:\Users\Mike\Downloads\a.txt' -Roots @('C:\Users\Mike\Downloads'))
        Assert-False -Condition (Test-MigrationPathUnderRoot -Path 'C:\Users\Mike\Downloads2\a.txt' -Roots @('C:\Users\Mike\Downloads'))
    }

    Test-Case -Name 'quarantine is refused outside the approved roots' -Body {
        Assert-False -Condition (Test-QuarantinePathSafe -Path 'C:\Windows\system32\drivers\a.sys' -Roots @('C:\Users\Mike\Downloads') -DenyPatterns $Config.DenyPathPatterns)
        Assert-True -Condition (Test-QuarantinePathSafe -Path 'C:\Users\Mike\Downloads\a.iso' -Roots @('C:\Users\Mike\Downloads') -DenyPatterns $Config.DenyPathPatterns)
    }

    Test-Case -Name 'quarantine path keeps the drive and relative folders' -Body {
        $Relative = Get-QuarantineRelativePath -Path 'C:\Users\Mike\Downloads\a.iso'
        Assert-Equal -Expected 'C\Users\Mike\Downloads\a.iso' -Actual $Relative
    }

    # -------------------------------------------------------------------------
    # Duplicate detection
    # -------------------------------------------------------------------------

    Test-Case -Name 'identical files produce one quarantine item' -Body {
        $Root = Join-Path -Path $TempRoot -ChildPath 'dups'
        New-MigrationDirectory -Path $Root | Out-Null

        $Content = 'same-content-' + ('x' * 2048)
        Set-Content -LiteralPath (Join-Path -Path $Root -ChildPath 'a.txt') -Value $Content
        Set-Content -LiteralPath (Join-Path -Path $Root -ChildPath 'b.txt') -Value $Content
        Set-Content -LiteralPath (Join-Path -Path $Root -ChildPath 'c.txt') -Value 'different-content'

        $Files = @(Get-ChildItem -LiteralPath $Root -File)
        $Items = @(Get-DuplicatePlanItem -Files $Files)

        Assert-Equal -Expected 1 -Actual $Items.Count
        Assert-Equal -Expected 'Quarantine' -Actual $Items[0].Action
        Assert-True -Condition ($Items[0].Path -ne (Join-Path -Path $Root -ChildPath 'a.txt')) -Because 'the oldest file must be kept'
    }

    Test-Case -Name 'same-name same-size folders are not duplicates' -Body {
        $Root = Join-Path -Path $TempRoot -ChildPath 'folders'
        $First = Join-Path -Path $Root -ChildPath 'one\1.0.0.0'
        $Second = Join-Path -Path $Root -ChildPath 'two\1.0.0.0'
        New-MigrationDirectory -Path $First | Out-Null
        New-MigrationDirectory -Path $Second | Out-Null

        Set-Content -LiteralPath (Join-Path -Path $First -ChildPath 'a.dll') -Value ('A' * 4096)
        Set-Content -LiteralPath (Join-Path -Path $Second -ChildPath 'b.dll') -Value ('B' * 4096)

        $Files = @(Get-ChildItem -LiteralPath $Root -File -Recurse)
        $Items = @(Get-DuplicatePlanItem -Files $Files)

        Assert-Equal -Expected 0 -Actual $Items.Count
    }

    # -------------------------------------------------------------------------
    # Installer cache
    # -------------------------------------------------------------------------

    Test-Case -Name 'old installer is proposed, recent one is not' -Body {
        $Root = Join-Path -Path $TempRoot -ChildPath 'installers'
        New-MigrationDirectory -Path $Root | Out-Null

        $Old = Join-Path -Path $Root -ChildPath 'old-setup.exe'
        $New = Join-Path -Path $Root -ChildPath 'new-setup.exe'
        Set-Content -LiteralPath $Old -Value 'old'
        Set-Content -LiteralPath $New -Value 'new'

        (Get-Item -LiteralPath $Old).LastWriteTime = (Get-Date).AddDays(-400)

        $Reference = Get-Date
        $Items = @(Get-InstallerCachePlanItem -Files @(Get-ChildItem -LiteralPath $Root -File) -Config $Config -ReferenceDate $Reference)

        Assert-Equal -Expected 1 -Actual $Items.Count
        Assert-Equal -Expected 'old-setup.exe' -Actual $Items[0].Name
        Assert-Equal -Expected 'Low' -Actual $Items[0].Risk
    }

    # -------------------------------------------------------------------------
    # Gate
    # -------------------------------------------------------------------------

    Test-Case -Name 'gate refuses a failed verification' -Body {
        $Gate = Test-CleanupGate -VerifyReport ([PSCustomObject]@{ GatePassed = $false; PlanId = 'plan-1'; MustCarryTotal = 5; MustCarryVerified = 2 }) -Plan ([PSCustomObject]@{ PlanId = 'plan-1' })
        Assert-False -Condition $Gate.Passed
    }

    Test-Case -Name 'gate refuses a report for another plan' -Body {
        $Gate = Test-CleanupGate -VerifyReport ([PSCustomObject]@{ GatePassed = $true; PlanId = 'plan-2'; MustCarryTotal = 5; MustCarryVerified = 5 }) -Plan ([PSCustomObject]@{ PlanId = 'plan-1' })
        Assert-False -Condition $Gate.Passed
    }

    Test-Case -Name 'gate opens for a complete matching report' -Body {
        $Gate = Test-CleanupGate -VerifyReport ([PSCustomObject]@{ GatePassed = $true; PlanId = 'plan-1'; MustCarryTotal = 5; MustCarryVerified = 5 }) -Plan ([PSCustomObject]@{ PlanId = 'plan-1' })
        Assert-True -Condition $Gate.Passed
    }

    Test-Case -Name 'stale rule proposes old files only' -Body {
        $Now = Get-Date '2026-12-07'
        $Files = @(
            [PSCustomObject]@{ Name = 'old.bin'; FullName = 'C:\Downloads\old.bin'; Length = 10; LastWriteTime = $Now.AddDays(-800); Extension = '.bin' }
            [PSCustomObject]@{ Name = 'new.bin'; FullName = 'C:\Downloads\new.bin'; Length = 10; LastWriteTime = $Now.AddDays(-10); Extension = '.bin' }
        )
        $Items = @(Get-StaleFilePlanItem -Entries $Files -Days 730 -ReferenceDate $Now)
        Assert-Equal -Expected 1 -Actual $Items.Count
        Assert-Equal -Expected 'StaleFile' -Actual $Items[0].Category
        Assert-Equal -Expected 'Quarantine' -Actual $Items[0].Action

        $Disabled = @(Get-StaleFilePlanItem -Entries $Files -Days 0 -ReferenceDate $Now)
        Assert-Equal -Expected 0 -Actual $Disabled.Count

        $OldFolder = New-Item -ItemType Directory -Path (Join-Path $TempRoot 'old-folder') -Force
        Set-Content -LiteralPath (Join-Path $OldFolder.FullName 'a.bin') -Value 'abc' -Encoding ASCII
        (Get-Item -LiteralPath (Join-Path $OldFolder.FullName 'a.bin')).LastWriteTime = $Now.AddDays(-900)
        $OldFolderItems = @(Get-StaleFilePlanItem -Entries @($OldFolder) -Days 730 -ReferenceDate $Now)
        Assert-Equal -Expected 1 -Actual $OldFolderItems.Count
        Assert-True -Condition ([long]$OldFolderItems[0].SizeBytes -gt 0)

        $LiveFolder = New-Item -ItemType Directory -Path (Join-Path $TempRoot 'live-folder') -Force
        Set-Content -LiteralPath (Join-Path $LiveFolder.FullName 'a.bin') -Value 'abc' -Encoding ASCII
        $LiveFolder.LastWriteTime = $Now.AddDays(-900)
        Assert-Equal -Expected 0 -Actual @(Get-StaleFilePlanItem -Entries @($LiveFolder) -Days 730 -ReferenceDate $Now).Count
    }

    Test-Case -Name 'config captures shortcuts, fences and portable utilities' -Body {
        Assert-Equal -Expected 2 -Actual (@($Config.ConfigFiles | Where-Object { $_.Name -like 'Desktop shortcuts*' }).Count)
        Assert-Equal -Expected 1 -Actual (@($Config.ConfigFiles | Where-Object { $_.Name -like '*Fences*' }).Count)
        Assert-Equal -Expected 1 -Actual (@($Config.RegistryKeys | Where-Object { $_.Key -eq 'HKCU\Software\Stardock\Fences' }).Count)
        Assert-Equal -Expected 1 -Actual (@($Config.FileTrees | Where-Object { $_.Name -eq 'Utilities' }).Count)
    }

    Test-Case -Name 'ssh private keys are recognised' -Body {
        Assert-True -Condition (Test-MigrationPrivateKeyFile -Name 'id_ed25519')
        Assert-True -Condition (Test-MigrationPrivateKeyFile -Name 'id_rsa')
        Assert-True -Condition (Test-MigrationPrivateKeyFile -Name 'id_ecdsa')
        Assert-True -Condition (Test-MigrationPrivateKeyFile -Name 'id_rsa_old')
        Assert-False -Condition (Test-MigrationPrivateKeyFile -Name 'id_ed25519.pub')
        Assert-False -Condition (Test-MigrationPrivateKeyFile -Name 'config')
        Assert-False -Condition (Test-MigrationPrivateKeyFile -Name 'known_hosts')
    }

    # -------------------------------------------------------------------------
    # Helpers and syntax
    # -------------------------------------------------------------------------

    Test-Case -Name 'missing registry property returns an empty string' -Body {
        $Object = [PSCustomObject]@{ DisplayName = 'Example' }
        Assert-Equal -Expected '' -Actual (Get-ObjectPropertyValue -InputObject $Object -Name 'Publisher')
        Assert-Equal -Expected 'Example' -Actual (Get-ObjectPropertyValue -InputObject $Object -Name 'DisplayName')
    }

    Test-Case -Name 'config paths resolve against the project root' -Body {
        Assert-Equal -Expected 'C:\project\logs' -Actual (Resolve-MigrationConfigPath -Path 'logs' -Root 'C:\project')
        Assert-Equal -Expected 'C:\project\SoftwareInventory' -Actual (Resolve-MigrationConfigPath -Path 'SoftwareInventory' -Root 'C:\project')

        $EnvPath = Resolve-MigrationConfigPath -Path '%TEMP%\mig' -Root 'C:\project'
        Assert-True -Condition ([System.IO.Path]::IsPathRooted($EnvPath)) -Because 'environment variables must expand'
        Assert-False -Condition ($EnvPath.Contains('%')) -Because 'no unexpanded variable may survive'
    }

    Test-Case -Name 'every script and module parses' -Body {
        $Files = @(Get-ChildItem -LiteralPath (Join-Path -Path $ProjectRoot -ChildPath 'bin') -Filter '*.ps1' -File) +
                 @(Get-ChildItem -LiteralPath (Join-Path -Path $ProjectRoot -ChildPath 'lib') -Filter '*.psm1' -File) +
                 @(Get-ChildItem -LiteralPath (Join-Path -Path $ProjectRoot -ChildPath 'tests') -Filter '*.ps1' -File)

        foreach ($File in $Files) {
            $Tokens = $null
            $Errors = $null
            [System.Management.Automation.Language.Parser]::ParseFile($File.FullName, [ref]$Tokens, [ref]$Errors) | Out-Null

            if ($Errors.Count -gt 0) {
                throw ('{0}: {1}' -f $File.Name, $Errors[0].Message)
            }
        }

        Assert-True -Condition ($Files.Count -gt 0)
    }
}
finally {
    if (Test-Path -LiteralPath $TempRoot) {
        Remove-Item -LiteralPath $TempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host ('Tests: {0} passed, {1} failed' -f $script:Passed, $script:Failed) -ForegroundColor $(if ($script:Failed -gt 0) { 'Red' } else { 'Green' })

if ($script:Failed -gt 0) {
    foreach ($Failure in $script:Failures) {
        Write-Host ('  - {0}' -f $Failure) -ForegroundColor Red
    }

    exit 1
}

exit 0
<#
.SYNOPSIS
    Unit tests for the Win11 migration pipeline.

.DESCRIPTION
    Dependency-free runner (no Pester) so the suite works on Windows
    PowerShell 5.1 and PowerShell 7 alike.  Covers the plan rules, duplicate
    detection, path safety, the cleanup gate, the quarantine path mapping and
    the regression that removed folder-level duplicate detection.

.PARAMETER Detailed
    Print every passing assertion, not just failures.

.EXAMPLE
    .\tests\Invoke-Tests.ps1

.EXAMPLE
    .\tests\Invoke-Tests.ps1 -Detailed

.NOTES
    Exit codes: 0 all tests passed, 1 one or more tests failed.
#>
