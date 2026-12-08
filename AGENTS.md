# AGENTS.md — working rules for this repository

These rules implement `DEVELOPMENT_STANDARDS.md`. Read both before changing
anything.

## Hard limits

- **Never commit, push, tag, merge or release without explicit approval.** The
  user owns every Git operation.
- **Never delete user data.** Cleanup moves files into the vault quarantine;
  only `05-Cleanup.ps1 -Mode Purge` removes anything, and only after the
  retention period.
- **Never weaken a safety check to make a test pass.** Fix the cause.
- Do not edit `SoftwareInventory/` or `logs/` by hand: both are generated and
  gitignored.

## Versioning (every iteration)

1. Increment `Version` in `Migration.config.psd1` using SemVer.
2. Update `# Version:` and `# Updated:` in the header of every file you touch.
   Format is exactly `# Version:  0.2.1` and `# Updated:  2026-12-07 CST`
   (two spaces after the colon, explicit time zone).
3. Add a `CHANGELOG.md` entry: version, date, summary, new functionality, fixes,
   breaking changes.
4. Version numbers stay consistent across config, headers and docs.

## PowerShell conventions

- Target **Windows PowerShell 5.1** and **PowerShell 7.x**; do not use syntax
  that only exists in 7 (`??`, `?:`, `-Parallel`).
- `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'` at the
  top of every script; `#Requires -Version 5.1` before the parameters.
- Comment-based help on every script and public function, including `.EXAMPLE`.
  Place the help block at the **end of the file**: Windows PowerShell 5.1 only
  binds script help when the block is the first or last item, and the required
  `# Version:` header occupies the top.
- `[CmdletBinding()]` on every script; add `SupportsShouldProcess` when an action
  changes the system, and guard it with `$PSCmdlet.ShouldProcess(...)`.
- Parameters and functions in `Verb-Noun` form. No aliases in scripts.
- No hardcoded user paths in code: put them in `Migration.config.psd1` and
  expand `%VARIABLES%` through `Expand-MigrationPath`.
- Exit codes: `0` success, `1` operational failure, `2` usage error.

## Architecture

- `bin/NN-*.ps1` are thin CLI shells: parameter handling, orchestration, exit
  codes.
- `lib/Migration.*.psm1` hold logic. Any rule that decides Keep/Uninstall/
  Disable/Quarantine belongs in `Migration.Plan.psm1` so it is unit-testable.
- Modules import each other through `$PSScriptRoot` only; never depend on the
  caller's working directory. Do not re-import a module with `-Force` from
  inside another module: it unloads the exports from the caller's scope.
- Generated artifacts are JSON (UTF-8 without BOM) or plain text.

## Safety invariants

1. `DenyPathPatterns` is evaluated before any file is proposed or moved.
2. Duplicate detection is content-only. Folder fingerprints are not used and
   must not come back: they flag unrelated directories as duplicates.
3. `AppDenyList` is evaluated before `AppRules`.
4. Anything unmatched is `Keep`.
5. `05-Cleanup.ps1` requires a passing `verify-report.json` with the same
   `PlanId`, and a plan generated on the same computer.
6. A plan item has `Action`, `Risk`, `Evidence` and `Restore`. There is no
   `Remove` boolean.

## Verification before delivery

```powershell
.\tests\Invoke-Tests.ps1
```

Then PSScriptAnalyzer, one directory per invocation (the `-Path` parameter
accepts a single path on PowerShell 7.6):

```powershell
foreach ($path in '.\bin', '.\lib', '.\tests') {
    Invoke-ScriptAnalyzer -Path $path -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
}
```

A clean run prints nothing. `deprecated/` is excluded on purpose: those files
are superseded and unchanged.

Report exactly what was executed and what could not be executed. Do not claim a
run you did not perform.

## Scope

Implement only the agreed iteration. Report unrelated defects instead of fixing
them silently, and record them in `CHANGELOG.md` under "Known limitations" or in
`docs/STRATEGY.md` under "Open decisions".
