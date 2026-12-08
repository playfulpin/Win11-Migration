# =============================================================================
# Migration.config.psd1 - site and policy settings for the migration pipeline
#
# Sourced by lib/Migration.Common.psm1 (Get-MigrationConfig).  Values are data
# only; no code is executed.
#
# Version:  0.2.2
# Updated:  2026-12-07 CST
# =============================================================================
@{
    Version          = '0.2.2'

    # Where capture artefacts live when -Vault is not passed on the command
    # line.  An external drive is strongly recommended (see README).
    DefaultVaultPath = 'D:\MigrationVault'

    # Relative to the project root; holds generated reports/plans.
    OutputDirectory  = 'SoftwareInventory'

    # Relative to the project root; per-run log files.
    LogDirectory     = 'logs'

    # Percent-encoded environment variables are expanded at runtime.
    ScanRoots = @(
        '%USERPROFILE%\Desktop'
        '%USERPROFILE%\Documents'
        '%USERPROFILE%\Downloads'
        '%USERPROFILE%\Pictures'
        '%USERPROFILE%\Music'
        '%USERPROFILE%\Videos'
    )

    # Paths never scanned, never hashed and never proposed for quarantine.
    # These are either system-owned, build output, or tool caches that must
    # survive (Windows Kits/ADK trees break if one copy is removed).
    DenyPathPatterns = @(
        '\\AppData(\\|$)'
        '\\Windows Kits(\\|$)'
        '\\Assessment and Deployment Kit(\\|$)'
        '\\System Volume Information(\\|$)'
        '\\\$Recycle\.Bin(\\|$)'
        '\\\.git(\\|$)'
        '\\node_modules(\\|$)'
        '\\__pycache__(\\|$)'
        '\\\.venv(\\|$)'
        '\\venv(\\|$)'
        '\\\.cargo(\\|$)'
        '\\\.rustup(\\|$)'
        '\\\.vs(\\|$)'
        '\\obj(\\|$)'
        '\\bin(\\|$)'
        '\\\.ssh(\\|$)'
    )

    # Duplicate detection is limited to files in this size band: smaller files
    # are noise, larger files make hashing dominate the runtime.
    DuplicateFileMinBytes = 1048576
    DuplicateFileMaxBytes = 2147483648

    # Installers/archives under InstallerRoots older than this are proposed
    # for quarantine only (never deleted) because they are re-downloadable.
    InstallerExtensions = @('.exe', '.msi', '.msix', '.appx', '.iso', '.zip', '.7z', '.rar', '.img')
    InstallerMinAgeDays = 180
    InstallerRoots      = @('%USERPROFILE%\Downloads')

    # Files under StaleFileRoots that were not written for this many days are
    # proposed for quarantine (reversible).  Last-write time is used, not
    # last-access: Windows disables access-time updates on most installs, so
    # an access-based rule would flag files that are used every day.
    # Set StaleFileDays to 0 to disable the rule.
    StaleFileDays  = 730
    StaleFileRoots = @('%USERPROFILE%\Downloads')

    # Applications matched here are proposed for removal.  'Match' is an exact
    # name; 'Pattern' uses -like wildcards.  Anything not matched is Keep.
    AppRules = @(
        @{ PackageType = 'AppX'; Match = 'Microsoft.Clipchamp';              Action = 'Uninstall'; Risk = 'Low';    Reason = 'Pre-installed consumer video editor.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.BingNews';               Action = 'Uninstall'; Risk = 'Low';    Reason = 'News feed app; background content fetch.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.BingWeather';            Action = 'Uninstall'; Risk = 'Low';    Reason = 'Weather app; redundant with web/phone.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.GamingApp';              Action = 'Uninstall'; Risk = 'Low';    Reason = 'Xbox PC app; not needed for development.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.Xbox.TCUI';               Action = 'Uninstall'; Risk = 'Low';    Reason = 'Xbox overlay UI library.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.XboxGameCallableUI';      Action = 'Uninstall'; Risk = 'Low';    Reason = 'Xbox overlay UI library.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.XboxSpeechToTextOverlay'; Action = 'Uninstall'; Risk = 'Low';    Reason = 'Xbox overlay UI library.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.XboxIdentityProvider';    Action = 'Uninstall'; Risk = 'Low';    Reason = 'Xbox Live identity provider.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.YourPhone';               Action = 'Uninstall'; Risk = 'Low';    Reason = 'Phone Link sync; idle background footprint.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.ZuneMusic';               Action = 'Uninstall'; Risk = 'Low';    Reason = 'Legacy Media Player / Groove wrapper.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.ZuneVideo';               Action = 'Uninstall'; Risk = 'Low';    Reason = 'Movies & TV storefront.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.Todos';                   Action = 'Uninstall'; Risk = 'Low';    Reason = 'To Do app; replaceable by any task manager.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.PowerAutomateDesktop';    Action = 'Uninstall'; Risk = 'Low';    Reason = 'RPA tool; only needed for desktop flows.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.MicrosoftOfficeHub';      Action = 'Uninstall'; Risk = 'Low';    Reason = 'Office promotional stub, not Office itself.' }
        @{ PackageType = 'AppX'; Match = 'MicrosoftTeams';                    Action = 'Uninstall'; Risk = 'Low';    Reason = 'Consumer Teams chat integration.' }
        @{ PackageType = 'AppX'; Match = 'MSTeams';                           Action = 'Uninstall'; Risk = 'Low';    Reason = 'Consumer Teams chat integration.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.GetHelp';                 Action = 'Uninstall'; Risk = 'Low';    Reason = 'Support stub app.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.Getstarted';              Action = 'Uninstall'; Risk = 'Low';    Reason = 'Tips app.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.MicrosoftSolitaireCollection'; Action = 'Uninstall'; Risk = 'Low'; Reason = 'Ad-supported casual games.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.People';                  Action = 'Uninstall'; Risk = 'Low';    Reason = 'Contacts app; superseded by web/mail.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.SkypeApp';                Action = 'Uninstall'; Risk = 'Low';    Reason = 'Skype consumer client.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.WindowsFeedbackHub';      Action = 'Uninstall'; Risk = 'Low';    Reason = 'Telemetry feedback reporter.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.WindowsMaps';             Action = 'Uninstall'; Risk = 'Low';    Reason = 'Offline maps app.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.Microsoft3DViewer';       Action = 'Uninstall'; Risk = 'Low';    Reason = '3D Viewer app.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.MixedReality.Portal';     Action = 'Uninstall'; Risk = 'Low';    Reason = 'Mixed Reality Portal.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.OneConnect';              Action = 'Uninstall'; Risk = 'Low';    Reason = 'Paid Wi-Fi/mobile plan upsell app.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.Print3D';                 Action = 'Uninstall'; Risk = 'Low';    Reason = '3D printing app.' }
        @{ PackageType = 'AppX'; Match = 'Microsoft.Copilot';                 Action = 'Uninstall'; Risk = 'Medium'; Reason = 'Windows Copilot integration; confirm it is not a dependency of your workflow.' }

        @{ PackageType = 'Win32'; Pattern = 'McAfee*';     Action = 'Uninstall'; Risk = 'Medium'; Reason = 'OEM antivirus trial; redundant with Defender.' }
        @{ PackageType = 'Win32'; Pattern = 'Norton*';     Action = 'Uninstall'; Risk = 'Medium'; Reason = 'OEM antivirus trial; heavy background footprint.' }
        @{ PackageType = 'Win32'; Pattern = 'WildTangent*'; Action = 'Uninstall'; Risk = 'Low';    Reason = 'OEM game launcher bloatware.' }
        @{ PackageType = 'Win32'; Pattern = 'ExpressVPN*'; Action = 'Uninstall'; Risk = 'Manual'; Reason = 'OEM VPN trial; confirm it is not your paid subscription.' }
    )

    # Checked before AppRules.  Guards against substring rules catching tools
    # you actually use (e.g. a 'Copilot' rule must never match GitHub Copilot).
    AppDenyList = @(
        'GitHub Copilot'
        'Microsoft.VisualStudio*'
        'Microsoft Visual Studio*'
        'Microsoft.VSCode*'
        'Microsoft.WindowsTerminal*'
        'Microsoft.PowerShell*'
    )

    # Services proposed for disabling.  Risk 'Manual' means: decide yourself.
    ServiceRules = @{
        DiagTrack        = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'Connected User Experiences and Telemetry.' }
        dmwappushservice = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'WAP push routing used for telemetry/MDM.' }
        SysMain          = @{ Action = 'DisableService'; Risk = 'Manual'; Reason = 'Superfetch; preference depends on storage type.' }
        MapsBroker       = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'Downloaded Maps Manager.' }
        RetailDemo       = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'Retail kiosk demo service.' }
        Fax              = @{ Action = 'DisableService'; Risk = 'Manual'; Reason = 'Fax service; only needed with a fax modem.' }
        XblAuthManager   = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'Xbox Live auth manager.' }
        XblGameSave      = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'Xbox Live game save sync.' }
        XboxNetApiSvc    = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'Xbox Live networking.' }
        XboxGipSvc       = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'Xbox accessory management.' }
        RemoteRegistry   = @{ Action = 'DisableService'; Risk = 'Low';    Reason = 'Remote registry access; hardening target.' }
        WerSvc           = @{ Action = 'DisableService'; Risk = 'Manual'; Reason = 'Windows Error Reporting.' }
    }

    # Scheduled tasks proposed for disabling.
    TaskRules = @(
        @{ Pattern = 'Microsoft Compatibility Appraiser'; Risk = 'Low'; Reason = 'Telemetry compatibility appraiser.' }
        @{ Pattern = 'ProgramDataUpdater';                Risk = 'Low'; Reason = 'Application Experience telemetry.' }
        @{ Pattern = 'Consolidator';                      Risk = 'Low'; Reason = 'Customer Experience Improvement Program.' }
        @{ Pattern = 'UsbCeip';                           Risk = 'Low'; Reason = 'Customer Experience Improvement Program.' }
        @{ Pattern = 'QueueReporting';                    Risk = 'Low'; Reason = 'Windows Error Reporting queue.' }
        @{ Pattern = 'MapsUpdateTask';                    Risk = 'Low'; Reason = 'Maps data update.' }
        @{ Pattern = 'MapsToastTask';                     Risk = 'Low'; Reason = 'Maps toast notifications.' }
        @{ Pattern = 'DmClient*';                         Risk = 'Low'; Reason = 'Feedback / SIUF client.' }
    )

    # Files and directories copied into the vault by 02-Capture.ps1.
    # Missing sources are skipped with a warning (they are not failures).
    ConfigFiles = @(
        @{ Name = 'PowerShell 7 all-hosts profile';   Source = '%USERPROFILE%\Documents\PowerShell\profile.ps1';                          Target = '%USERPROFILE%\Documents\PowerShell\profile.ps1';                          MustCarry = $true; Sensitive = $false }
        @{ Name = 'PowerShell 7 profile';             Source = '%USERPROFILE%\Documents\PowerShell\Microsoft.PowerShell_profile.ps1';   Target = '%USERPROFILE%\Documents\PowerShell\Microsoft.PowerShell_profile.ps1';   MustCarry = $true; Sensitive = $false }
        @{ Name = 'Windows PowerShell all-hosts';     Source = '%USERPROFILE%\Documents\WindowsPowerShell\profile.ps1';                   Target = '%USERPROFILE%\Documents\WindowsPowerShell\profile.ps1';                   MustCarry = $true; Sensitive = $false }
        @{ Name = 'Windows PowerShell profile';       Source = '%USERPROFILE%\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1'; Target = '%USERPROFILE%\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1'; MustCarry = $true; Sensitive = $false }
        @{ Name = 'Windows Terminal settings';        Source = '%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'; Target = '%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'; MustCarry = $true; Sensitive = $false }
        @{ Name = 'Git config';                       Source = '%USERPROFILE%\.gitconfig';                                                Target = '%USERPROFILE%\.gitconfig';                                                MustCarry = $true; Sensitive = $false }
        @{ Name = 'VS Code user settings';            Source = '%APPDATA%\Code\User\settings.json';                                       Target = '%APPDATA%\Code\User\settings.json';                                       MustCarry = $true; Sensitive = $false }
        @{ Name = 'SSH configuration';                Source = '%USERPROFILE%\.ssh';                                                       Target = '%USERPROFILE%\.ssh';                                                       MustCarry = $true; Sensitive = $true }
        @{ Name = 'Desktop shortcuts (user)';         Source = '%USERPROFILE%\Desktop';                                                    Target = '%USERPROFILE%\Desktop';                                                    MustCarry = $true;  Sensitive = $false; Patterns = @('*.lnk') }
        @{ Name = 'Desktop shortcuts (public)';       Source = '%PUBLIC%\Desktop';                                                          Target = '%PUBLIC%\Desktop';                                                          MustCarry = $false; Sensitive = $false; Patterns = @('*.lnk') }
        @{ Name = 'Stardock Fences backups';          Source = '%APPDATA%\Stardock\Fences\Backups';                                        Target = '%APPDATA%\Stardock\Fences\Backups';                                        MustCarry = $true;  Sensitive = $false }
    )

    # Registry keys exported with `reg export` and imported by 03-Build.ps1
    # only when -RestoreRegistry is passed.
    RegistryKeys = @(
        @{ Name = 'User environment variables'; Key = 'HKCU\Environment';                                                          MustCarry = $true }
        @{ Name = 'Explorer preferences';       Key = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced';           MustCarry = $true }
        @{ Name = 'File associations (user)';   Key = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts';            MustCarry = $false }
        @{ Name = 'Console settings';           Key = 'HKCU\Console';                                                               MustCarry = $false }
        @{ Name = 'Stardock Fences';             Key = 'HKCU\Software\Stardock\Fences';                                              MustCarry = $true }
    )

    # Personal trees.  Recorded in the manifest always; copied to the vault
    # only when 02-Capture.ps1 -CopyTrees is passed.
    FileTrees = @(
        @{ Name = 'Desktop';   Source = '%USERPROFILE%\Desktop';   MustCarry = $true }
        @{ Name = 'Documents'; Source = '%USERPROFILE%\Documents'; MustCarry = $true }
        @{ Name = 'Pictures';  Source = '%USERPROFILE%\Pictures';  MustCarry = $true }
        @{ Name = 'Videos';    Source = '%USERPROFILE%\Videos';    MustCarry = $false }
        @{ Name = 'Music';     Source = '%USERPROFILE%\Music';     MustCarry = $false }
        @{ Name = 'Code';      Source = 'C:\git_root';             MustCarry = $true }
        @{ Name = 'Utilities'; Source = 'C:\Utilities';            MustCarry = $true }
    )

    # Quarantined items are purged only after this many days.
    RetentionDays = 30
}
