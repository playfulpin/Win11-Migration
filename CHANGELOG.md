# Changelog

All notable changes to this project are documented here. Format follows
Keep a Changelog; the project uses Semantic Versioning.

## [0.2.0] - 2026-12-07

First iteration with the phase pipeline. Supersedes the ad-hoc audit script.

### Added

- `bin/01-Audit.ps1` — read-only audit that writes `cleanup-plan.json` and
  `audit-report.txt`, plus `apps.csv`, `apps.json` and `winget-export.json`.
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
