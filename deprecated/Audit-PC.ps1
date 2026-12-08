#Requires -RunAsAdministrator

$ReportTxt  = "C:\git_root\Win11-Migration\SoftwareInventory\PC-Cleanup-Report.txt"
$ReportJson = "C:\git_root\Win11-Migration\SoftwareInventory\PC-Cleanup-Audit.json"

Write-Host "Starting Step 1 PC Audit (Read-Only)..." -ForegroundColor Cyan

# ==============================================================================
# 1. UNNECESSARY SOFTWARE (Win32 Apps & Appx/Store Bloatware)
# ==============================================================================
Write-Host "[1/4] Scanning installed software & Store packages..." -ForegroundColor Yellow

$BloatRules = @{
    "Clipchamp"             = "Pre-installed consumer video editor; safe to remove if unused."
    "BingNews"              = "Windows News feed bloatware; runs background content fetches."
    "BingWeather"           = "Pre-installed Weather widget app; redundant if using web/phone."
    "Copilot"               = "Windows AI sidebar integration; consumes background memory."
    "MicrosoftOfficeHub"    = "Office promotional stub/ad launcher (not actual Office apps)."
    "Solitaire"             = "Pre-installed ad-supported casual games."
    "PowerAutomateDesktop"  = "RPA automation tool; unnecessary unless building desktop flows."
    "Todos"                 = "Microsoft To Do app; safe to remove if using another task manager."
    "FeedbackHub"           = "Diagnostic telemetry/feedback reporter."
    "WindowsMaps"           = "Offline maps app; rarely needed on desktop PCs."
    "Xbox"                  = "Xbox gaming overlay/identity services; unneeded if not gaming on PC."
    "YourPhone"             = "Phone Link background sync service; consumes RAM if unpaired."
    "ZuneMusic"             = "Legacy Media Player/Groove wrapper."
    "ZuneVideo"             = "Movies & TV storefront app."
    "Teams"                 = "Consumer Microsoft Teams chat integration."
    "OneDrive"              = "Cloud sync client (already targeted in previous cleanup)."
    "McAfee"                = "Third-party OEM antivirus bloatware; redundant with Windows Defender."
    "Norton"                = "Third-party OEM antivirus bloatware; heavy background footprint."
    "ExpressVPN"            = "Pre-installed OEM VPN trialware."
    "Dropbox"               = "OEM promotional cloud storage stub."
    "WildTangent"           = "OEM pre-installed game launcher bloatware."
}

$FlaggedSoftware = @()

$AppxList = Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Select-Object Name, PackageFullName -Unique
foreach ($App in $AppxList) {
    foreach ($Pattern in $BloatRules.Keys) {
        if ($App.Name -match $Pattern) {
            $FlaggedSoftware += [PSCustomObject]@{
                Type       = "AppxPackage"
                Name       = $App.Name
                Identifier = $App.PackageFullName
                Reason     = $BloatRules[$Pattern]
                Remove     = $true
            }
            break
        }
    }
}

$UninstallPaths = @(
    "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
    "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*"
)
$Win32Apps = Get-ItemProperty $UninstallPaths -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName }
foreach ($App in $Win32Apps) {
    foreach ($Pattern in $BloatRules.Keys) {
        if ($App.DisplayName -match $Pattern) {
            $FlaggedSoftware += [PSCustomObject]@{
                Type       = "Win32Program"
                Name       = $App.DisplayName
                Identifier = $App.UninstallString
                Reason     = $BloatRules[$Pattern]
                Remove     = $true
            }
            break
        }
    }
}

# ==============================================================================
# 2. DUPLICATE FILES & DUPLICATE FOLDERS (Fast Single-Pass Scan)
# ==============================================================================
Write-Host "[2/4] Scanning user libraries for duplicates (files <= 500 MB)..." -ForegroundColor Yellow

$ScanRoots = @(
    "$env:USERPROFILE\Desktop",
    "$env:USERPROFILE\Documents",
    "$env:USERPROFILE\Downloads",
    "$env:USERPROFILE\Pictures",
    "$env:USERPROFILE\Music",
    "$env:USERPROFILE\Videos"
) | Where-Object { Test-Path $_ }

$ExcludeDirPattern = '\\(\.git|node_modules|\.venv|venv|__pycache__|\.cargo|\.rustup|target|obj|bin|\.vs)(\\|$)'

$AllFiles = foreach ($Root in $ScanRoots) {
    Get-ChildItem -Path $Root -File -Recurse -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Length -gt 0 -and
            $_.Length -le 500MB -and
            -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
            -not ($_.Attributes -band [IO.FileAttributes]::Offline) -and
            $_.FullName -notmatch $ExcludeDirPattern
        }
}

Write-Host "      Found $($AllFiles.Count) local files. Hashing size-matched candidates..." -ForegroundColor DarkGray

$DuplicateFiles = @()
$SizeGroups = $AllFiles | Group-Object Length | Where-Object { $_.Count -gt 1 }

foreach ($Group in $SizeGroups) {
    $Hashed = $Group.Group | ForEach-Object {
        $Hash = (Get-FileHash -Path $_.FullName -Algorithm SHA256 -ErrorAction SilentlyContinue).Hash
        if ($Hash) {
            [PSCustomObject]@{
                Hash         = $Hash
                FullName     = $_.FullName
                SizeMB       = [math]::Round($_.Length / 1MB, 2)
                LastModified = $_.LastWriteTime
            }
        }
    }
    $HashGroups = $Hashed | Group-Object Hash | Where-Object { $_.Count -gt 1 }
    foreach ($HGroup in $HashGroups) {
        $Sorted = $HGroup.Group | Sort-Object LastModified
        $Original = $Sorted[0].FullName
        for ($i = 1; $i -lt $Sorted.Count; $i++) {
            $DuplicateFiles += [PSCustomObject]@{
                DuplicatePath = $Sorted[$i].FullName
                OriginalPath  = $Original
                SizeMB        = $Sorted[$i].SizeMB
                Reason        = "Exact SHA256 content match with '$Original'."
                Remove        = $true
            }
        }
    }
}

$FolderStats = @{}
foreach ($File in $AllFiles) {
    $Dir = $File.DirectoryName
    if (-not $FolderStats.ContainsKey($Dir)) {
        $FolderStats[$Dir] = @{ Count = 0; Bytes = [long]0 }
    }
    $FolderStats[$Dir].Count++
    $FolderStats[$Dir].Bytes += $File.Length
}

$FolderFingerprints = foreach ($Dir in $FolderStats.Keys) {
    $LeafName = Split-Path -Path $Dir -Leaf
    $Count    = $FolderStats[$Dir].Count
    $Bytes    = $FolderStats[$Dir].Bytes
    [PSCustomObject]@{
        Name        = $LeafName
        FullName    = $Dir
        FileCount   = $Count
        TotalBytes  = $Bytes
        Fingerprint = "$LeafName|$Count|$Bytes"
    }
}

$DuplicateFolders = @()
$DupFolderGroups = $FolderFingerprints | Group-Object Fingerprint | Where-Object { $_.Count -gt 1 -and $_.Group[0].FileCount -gt 0 }
foreach ($FGroup in $DupFolderGroups) {
    $SortedFolders = $FGroup.Group | Sort-Object FullName
    $PrimaryFolder = $SortedFolders[0].FullName
    for ($i = 1; $i -lt $SortedFolders.Count; $i++) {
        $DuplicateFolders += [PSCustomObject]@{
            DuplicateFolder = $SortedFolders[$i].FullName
            MatchesFolder   = $PrimaryFolder
            FileCount       = $SortedFolders[$i].FileCount
            SizeMB          = [math]::Round($SortedFolders[$i].TotalBytes / 1MB, 2)
            Reason          = "Identical folder name, file count ($($SortedFolders[$i].FileCount)), and byte size as '$PrimaryFolder'."
            Remove          = $true
        }
    }
}

# ==============================================================================
# 3. UNNECESSARY SERVICES
# ==============================================================================
Write-Host "[3/4] Auditing Windows Services..." -ForegroundColor Yellow

$ServiceRules = @{
    "DiagTrack"         = "Connected User Experiences and Telemetry; sends diagnostic data to Microsoft."
    "dmwappushservice"  = "WAP Push Message Routing Service; used for telemetry/MDM push."
    "SysMain"           = "Superfetch; preloads apps into RAM (unnecessary on fast NVMe SSDs)."
    "MapsBroker"        = "Downloaded Maps Manager; background service for Windows Maps app."
    "RetailDemo"        = "Retail Demo Service; only used for store display kiosks."
    "Fax"               = "Windows Fax service; obsolete unless using a physical fax modem."
    "XblAuthManager"    = "Xbox Live Auth Manager; unnecessary if not using Xbox services."
    "XblGameSave"       = "Xbox Live Game Save sync; unnecessary if not playing Xbox/Store games."
    "XboxNetApiSvc"     = "Xbox Live Networking Service; unnecessary without Xbox Live."
    "XboxGipSvc"        = "Xbox Accessory Management Service; only needed for Xbox wireless dongles."
    "RemoteRegistry"    = "Allows remote users to modify registry settings (security hardening target)."
    "WerSvc"            = "Windows Error Reporting Service; uploads crash dumps to Microsoft."
}

$FlaggedServices = @()
$Services = Get-Service -ErrorAction SilentlyContinue
foreach ($Svc in $Services) {
    if ($ServiceRules.ContainsKey($Svc.Name) -and $Svc.StartType -ne "Disabled") {
        $FlaggedServices += [PSCustomObject]@{
            ServiceName = $Svc.Name
            DisplayName = $Svc.DisplayName
            Status      = $Svc.Status.ToString()
            StartType   = $Svc.StartType.ToString()
            Reason      = $ServiceRules[$Svc.Name]
            Disable     = $true
        }
    }
}

# ==============================================================================
# 4. TELEMETRY & NON-ESSENTIAL SCHEDULED TASKS
# ==============================================================================
Write-Host "[4/4] Auditing Scheduled Tasks..." -ForegroundColor Yellow

$TaskPatterns = "Appraiser|ProgramDataUpdater|Consolidator|UsbCeip|QueueReporting|MapsUpdate|MapsToast|DmClient"
$FlaggedTasks = Get-ScheduledTask -ErrorAction SilentlyContinue |
    Where-Object { $_.State -ne "Disabled" -and $_.TaskName -match $TaskPatterns } |
    ForEach-Object {
        [PSCustomObject]@{
            TaskName = $_.TaskName
            TaskPath = $_.TaskPath
            State    = $_.State.ToString()
            Disable  = $true
        }
    }

# ==============================================================================
# EXPORT REPORTS
# ==============================================================================
$ReportDir = Split-Path -Path $ReportTxt -Parent
if (-not (Test-Path $ReportDir)) {
    New-Item -Path $ReportDir -ItemType Directory -Force | Out-Null
}

$AuditSummary = [PSCustomObject]@{
    GeneratedAt      = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    FlaggedSoftware  = $FlaggedSoftware
    DuplicateFiles   = $DuplicateFiles
    DuplicateFolders = $DuplicateFolders
    FlaggedServices  = $FlaggedServices
    FlaggedTasks     = $FlaggedTasks
}

$AuditSummary | ConvertTo-Json -Depth 5 | Set-Content -Path $ReportJson -Encoding UTF8

$ReportContent = @"
PC CLEANUP AUDIT REPORT ($($AuditSummary.GeneratedAt))
====================================================
Flagged Software : $($FlaggedSoftware.Count)
Duplicate Files  : $($DuplicateFiles.Count)
Duplicate Folders: $($DuplicateFolders.Count)
Flagged Services : $($FlaggedServices.Count)
Flagged Tasks    : $($FlaggedTasks.Count)

--- FLAGGED SOFTWARE ---
$($FlaggedSoftware | Format-Table Name, Type, Reason -AutoSize | Out-String)

--- FLAGGED SERVICES ---
$($FlaggedServices | Format-Table ServiceName, Status, StartType, Reason -AutoSize | Out-String)

--- FLAGGED SCHEDULED TASKS ---
$($FlaggedTasks | Format-Table TaskName, TaskPath, State -AutoSize | Out-String)

--- DUPLICATE FILES ---
$($DuplicateFiles | Format-Table DuplicatePath, SizeMB -AutoSize | Out-String)

--- DUPLICATE FOLDERS ---
$($DuplicateFolders | Format-Table DuplicateFolder, FileCount, SizeMB -AutoSize | Out-String)
"@

$ReportContent | Set-Content -Path $ReportTxt -Encoding UTF8

Write-Host "Audit complete! Reports saved to:`n - $ReportTxt`n - $ReportJson" -ForegroundColor Green
