# Changelog

All notable changes to this project are documented here. Format follows
Keep a Changelog; the project uses Semantic Versioning.

## [0.2.3] - 2026-12-08

### Added

- `docs/NEXT.md`: transfer sizing measured on this PC (about 64 GB of file
  trees, about 32 GB without Videos and Music) and a phased test checklist
  covering audit, cleanup, capture, transfer, build, gate and decommission,
  with the gaps that have never been executed called out. WSL is excluded
  because the distro is exported and imported separately.

### Changed

- Version 0.2.3. Documentation only; no behaviour changes.

## [0.2.2] - 2026-12-08

Cleanup can now run before the new PC exists, and the special cases that were
being moved by hand are part of the pipeline.

### Added

- Stale-file rule: top-level entries under `StaleFileRoots` that have not been
  written for `StaleFileDays` (default 730, Downloads) are proposed for
  quarantine with `Risk = Manual`. A folder is proposed only when its newest
  file is older than the threshold, and then as one item, so a tree is never
  split by file-level quarantine. Last-write time is used because Windows
  disables access-time updates on most installs. Set `StaleFileDays = 0` to
  disable.
- `05-Cleanup.ps1 -AllowUnverified` permits `-Mode Quarantine` without a verify
  report, for cleaning the old PC first. `Purge` still refuses without a
  report. Every move is logged and `Restore-Quarantine.ps1` undoes it.
- Desktop shortcuts: `*.lnk` from the user and public desktops are captured and
  merged back into the existing desktops; existing links are kept unless
  `03-Build.ps1 -Force` is passed.
- Stardock Fences: `%APPDATA%\Stardock\Fences\Backups` is captured as a
  directory and `HKCU\Software\Stardock\Fences` is exported with the registry
  keys.
- `C:\Utilities` is a captured file tree; portable tools are copied back
  rather than installed.

### Changed

- `ConfigFiles` items accept `Patterns`, applied to directory sources by
  capture, restore and verify. The capture manifest records the patterns.
- Quarantine accepts paths under `StaleFileRoots` as approved roots.
- `Test-QuarantinePathSafe` accepts an empty `DenyPathPatterns` instead of
  failing to bind; the check still requires the path to be inside a root.
- On the reference machine the plan grew from 954 to 964 items (60.0 GB):
  617 installers and 10 stale entries, most of it two untouched folders in
  Downloads (23.5 GB and 1.1 GB). Scanning downloads recursively instead would
  have proposed 4,838 individual files and split those trees apart.
- Version 0.2.2.

### Testing

- `tests/Invoke-Tests.ps1`: 25 tests pass on Windows PowerShell 5.1 and
  PowerShell 7.6.10.
- PSScriptAnalyzer over bin, lib and tests: 0 findings.
- `01-Audit.ps1` re-run against this machine.
- Integration fixture re-run, including shortcut capture and
  `-AllowUnverified` quarantine.

## [0.2.1] - 2026-12-07

Review pass over 0.2.0. Two findings would have blocked a real migration.

### Fixed

- The cleanup gate could never open on a new PC. `02-Capture.ps1` marked every
  non-Windows registry entry as required, so `04-Verify.ps1` demanded roughly
  600 applications (driver packages, OEM utilities, updaters) that a fresh
  install does not reproduce. Applications are now reported by verification but
  excluded from the gate; only captured artefacts (config files, registry keys,
  WSL distros, copied trees) can block cleanup.
- Capturing `.ssh` copied private keys (`id_*`) into the vault by default.
  Private keys are now skipped unless `-IncludePrivateKeys` is passed.
- `03-Build.ps1 -ApplyHardening` aborted the whole run when a single service
  did not exist on the new PC. Each item is applied independently and failures
  are recorded in the build report.
- Directory capture now includes hidden and system children.
- `04-Verify.ps1` called `Get-AppxPackage` once per application (~70 s on the
  reference machine). It loads the package and uninstall lists once.

### Changed

- `02-Capture.ps1` no longer takes `-Plan`: the plan no longer influences the
  manifest because it no longer decides which applications are required.
- `05-Cleanup.ps1 -Mode Preview` runs without `-VerifyReport`; Quarantine and
  Purge still require it.

### Removed

- Absolute-path test in `02-Capture.ps1` that could not fail.
- Unused `$script:ModuleVersion` in `Migration.Common.psm1`.
- Redundant elevation pre-check in `01-Audit.ps1`; the inventory module already
  warns when `-AllUsers` is unavailable.
- Redundant gate branch for a report whose `GatePassed` contradicts its own
  counts.
- `apps.json`, written by `01-Audit.ps1` and `02-Capture.ps1` but read by
  nothing; `apps.csv` and the manifest cover the same data.
- `PSReviewUnusedParameter` exclusion, so the rule can catch unused parameters
  again.

### Testing

- `tests/Invoke-Tests.ps1`: 23 tests pass on Windows PowerShell 5.1 and
  PowerShell 7.6.10.
- PSScriptAnalyzer over bin, lib and tests: 0 findings, with
  PSReviewUnusedParameter enabled again.
- Integration fixture: capture, verify, preview and quarantine all exit 0;
  the gate passes 4/4 on captured artefacts, the SSH private key is skipped
  while `id_ed25519.pub` and `config` are captured, and Preview runs without
  a verify report.
- `01-Audit.ps1` re-run against this machine (954 items).

## [0.2.0] - 2026-12-07

First iteration with the phase pipeline. Supersedes the ad-hoc audit script.

### Added

- `bin/01-Audit.ps1` — read-only audit that writes `cleanup-plan.json` and
  `audit-report.txt`, plus `apps.csv` and `winget-export.json`.
- `bin/02-Capture.ps1` — writes `capture-manifest.json` and copies configuration
  files, registry exports, the winget package list and (with `-CopyTrees`)
  personal file trees into a vault. WSL distros are recorded with their export
  commands instead of being exported.
- `bin/03-Build.ps1` — `winget import`, configuration restore, opt-in registry
  import and opt-in hardening application on the new PC.
- `bin/04-Verify.ps1` — verifies every manifest item against the new PC and
  writes `verify-report.json`, which is the cleanup gate.
- `bin/05-Cleanup.ps1` — `Preview`, `Quarantine` and `Purge` modes. Quarantine
  moves items into the vault, logs every move and generates
  `Restore-Quarantine.ps1`. Purge removes only expired quarantine runs.
- `lib/Migration.Common.psm1`, `Migration.Inventory.psm1`,
  `Migration.Plan.psm1` — configuration, inventory, plan rules and safety
  helpers.
- `Migration.config.psd1` — all site and policy settings in one place.
- `tests/Invoke-Tests.ps1` — dependency-free unit tests (no Pester required).
- `PSScriptAnalyzerSettings.psd1` — analyzer configuration and severity.
- `README.md`, `docs/STRATEGY.md`, `docs/DECOMMISSION.md`, `AGENTS.md`.

### Changed

- Software inventory now uses `winget export` instead of parsing the localized
  `winget list` table. The old parser silently produced zero rows on non-English
  Windows and never produced the file `winget import` needs.
- Plan items use `Action` (`Keep`, `Uninstall`, `DisableService`, `DisableTask`,
  `Quarantine`), `Risk`, `Evidence` and `Restore` instead of a `Remove` boolean.

### Fixed

- Duplicate-folder detection produced false positives (471 on the reference
  machine) by treating leaf name plus file count plus byte size as identity.
  Folder-level duplicate detection was removed; duplicates are content-only.
- `Copilot` matched `GitHub Copilot`. Application rules now use exact names, and
  `AppDenyList` is evaluated first.
- The TXT report truncated long paths; the new report prints full paths.
- Configuration paths (`LogDirectory`, `OutputDirectory`) are now expanded and
  resolved against the project root. A `%VARIABLE%` value previously created a
  literal folder in the working directory.
- Audit reports record the machine, the plan id and the version, so artefacts
  from two PCs can be told apart.

### Removed

- Service and task findings are only recorded when they are actionable; the old
  audit listed every matched service even when already disabled.

### Breaking

- `Audit-PC.ps1` and `Get-InstalledSoftware.ps1` are superseded. They were moved
  to `deprecated/` unchanged and are not part of the pipeline.

### Testing

- `tests/Invoke-Tests.ps1`: 23 tests covering deny-list precedence, exact
  application matching, deny paths, duplicate detection, the folder false-positive
  regression, installer age rules, the cleanup gate, quarantine path mapping and
  script parsing.

### Known limitations

- `-CopyTrees` uses `robocopy` without exclusions; `.git` and `node_modules` are
  copied along with the code trees.
- `04-Verify.ps1` compares tree file count and total bytes unless `-DeepHash` is
  passed.
- WSL export/import, licence transfer and account deauthorisation remain manual.
