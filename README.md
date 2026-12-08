# Win11-Migration

Reproducible rebuild of a Windows 11 workstation on new hardware, plus a
gated cleanup of the old PC.

The OS is **not** cloned. A fresh Windows 11 install is rebuilt from a capture
vault: package list, configuration files, registry branches, WSL distro list
and personal file trees. Cloning is avoided because it carries the old
machine's drivers, device state and accumulated cruft across.

Version: **0.2.3**

## Phase model

| # | Phase | Script | Runs on | Writes |
|---|---|---|---|---|
| 1 | Audit | `bin/01-Audit.ps1` | old PC | `SoftwareInventory/cleanup-plan.json`, `audit-report.txt`, `apps.csv`, `winget-export.json` |
| 2 | Capture | `bin/02-Capture.ps1` | old PC | `<vault>/manifests/capture-manifest.json` + vault contents |
| 3 | Build | `bin/03-Build.ps1` | **new PC** | `build-report.json`, `manual-install-list.csv` |
| 4 | Verify | `bin/04-Verify.ps1` | **new PC** | `verify-report.json` (the cleanup gate) |
| 5 | Cleanup | `bin/05-Cleanup.ps1` | old PC | `<vault>/quarantine/<run>/` + restore script |
| 6 | Decommission | manual | old PC | see [docs/DECOMMISSION.md](docs/DECOMMISSION.md) |

Cleanup is split in two. The audit produces *decisions* (which apps to drop,
which services to disable); those hardening decisions are applied on the **new**
PC by `03-Build.ps1 -ApplyHardening`. The old PC is only touched by
`05-Cleanup.ps1`, after `04-Verify.ps1` reports that every required item
exists on the new PC.

## Quick start

```powershell
# 1. Old PC: read-only audit and capture
.\bin\01-Audit.ps1
.\bin\02-Capture.ps1 -Vault E:\MigrationVault -CopyTrees

# 2. Export WSL distros (the exact commands are written for you)
Get-Content E:\MigrationVault\wsl\export-commands.txt

# 3. New PC: install Windows, drivers, then rebuild
.\bin\03-Build.ps1 -Vault E:\MigrationVault -WhatIf
.\bin\03-Build.ps1 -Vault E:\MigrationVault -ApplyHardening -Plan .\SoftwareInventory\cleanup-plan.json
.\bin\04-Verify.ps1 -Vault E:\MigrationVault -Plan .\SoftwareInventory\cleanup-plan.json

# 4. Old PC: review, quarantine, then purge after the retention period
.\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json
.\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -VerifyReport .\SoftwareInventory\verify-report.json -Mode Quarantine
.\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -VerifyReport .\SoftwareInventory\verify-report.json -Mode Purge
```

`05-Cleanup.ps1` refuses to run unless `verify-report.json` has
`GatePassed: true` **and** carries the same `PlanId` as the plan.

## Cleaning the old PC first

The gate exists to stop cleanup before its files are safe. For local junk that
can be re-created (duplicate files, old installers, stale downloads) the
quarantine itself is that safety net, so cleanup can run before the new PC
exists:

```powershell
.\bin\01-Audit.ps1                       # writes cleanup-plan.json
# review SoftwareInventory\cleanup-plan.json; delete or edit items freely
.\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -Mode Quarantine -AllowUnverified -WhatIf
.\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -Mode Quarantine -AllowUnverified
```

Quarantine moves items into the vault, logs every move and writes
`Restore-Quarantine.ps1`. `-AllowUnverified` is refused for `Purge`; nothing is
actually deleted until the retention period has passed. The plan proposes three
kinds of file: byte-identical duplicates (SHA256), installers and archives under
`InstallerRoots` older than `InstallerMinAgeDays`, and untouched top-level
entries under `StaleFileRoots` (`StaleFileDays`, 730 days, Downloads by
default). A folder is proposed only when its newest file is older than the
threshold, and it is moved whole, so a tree is never split. Set
`StaleFileDays = 0` to disable.

## Special cases

- **Desktop shortcuts**: `*.lnk` files from the user and public desktops are
  captured and merged back into the existing desktops. Existing links are kept
  unless `03-Build.ps1 -Force` is passed.
- **Portable tools in `C:\Utilities`**: captured as a file tree. After the new
  install, copy `vault\trees\Utilities` back to `C:\Utilities`; nothing is
  installed or registered.
- **Stardock Fences**: `%APPDATA%\Stardock\Fences\Backups` is captured and
  `HKCU\Software\Stardock\Fences` is exported. On the new PC install Fences,
  restore the backups folder, run `03-Build.ps1 -RestoreRegistry` (or import the
  `.reg` file), then sign out and back in.

## Requirements

- Windows PowerShell 5.1 or PowerShell 7.x (both verified).
- `winget` (App Installer) for package export/import. The registry inventory
  still works without it.
- `robocopy` for `02-Capture.ps1 -CopyTrees` (built into Windows).
- An absolute vault path with room for the captured trees. Default is
  `D:\MigrationVault` in `Migration.config.psd1`.

## Folder map

```
bin/            01-Audit, 02-Capture, 03-Build, 04-Verify, 05-Cleanup
lib/            Migration.Common / Inventory / Plan modules
tests/          Invoke-Tests.ps1 (dependency-free unit tests)
docs/           STRATEGY.md, DECOMMISSION.md
SoftwareInventory/  generated reports (gitignored)
logs/           per-run logs (gitignored)
deprecated/     superseded scripts, kept read-only
```

## Safety model

1. **Nothing on the old PC is deleted by these scripts.** Cleanup moves items
   into `<vault>\quarantine\<run>\`, writes `quarantine-log.json` and generates
   `Restore-Quarantine.ps1`. Only `-Mode Purge`, after the retention period,
   removes anything.
2. **A gate precedes cleanup.** Every captured artefact must be verified, for
   the same plan, before the old PC is touched. Installed applications are
   reported but do not gate cleanup: a fresh install never reproduces every
   registry entry. `-Mode Quarantine -AllowUnverified` skips the gate for local
   junk cleanup before migration; `Purge` always requires a passing report.
3. **Paths are checked twice.** The plan only proposes items inside configured
   scan roots and outside `DenyPathPatterns`; the executor re-checks both
   before moving a file.
4. **Plans are machine-bound.** A plan generated on another computer is
   refused, because its paths describe another disk.
5. **Defaults are conservative.** Unmatched software is `Keep`. `SysMain`
   disabling is `Manual`. Registry restore is opt-in.
6. **The vault is not encrypted by the pipeline.** It holds configuration
   files, registry exports and, with `-CopyTrees`, personal data. Put it on a
   BitLocker-encrypted drive or inside a VeraCrypt container; making the code
   repository private does nothing for the vault, which lives outside it. SSH
   private keys are excluded unless `-IncludePrivateKeys` is passed.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | success / gate passed |
| 1 | operational failure / gate refused |
| 2 | usage error |

## Versioning

Semantic versioning. Every executable file carries `# Version:` and
`# Updated:` in its header, and every iteration updates `CHANGELOG.md` — see
`AGENTS.md` and `DEVELOPMENT_STANDARDS.md`.
