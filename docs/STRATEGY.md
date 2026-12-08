# Migration strategy

> Supersedes `Win 11 PC migration strategy blueprint.md`, which covered only
> capture and stopped before verification, cleanup and decommission.

Version: **0.2.2**

## Goal and non-goals

**Goal:** a new Windows 11 PC that behaves like the old one — same apps, same
configs, same data — rebuilt on a clean OS, with the old PC retired only after
the new one is proven.

**Non-goals:** cloning or imaging the OS, migrating device drivers, moving
Windows activation state, preserving application caches and machine-specific
state. Those are exactly the pieces that break when hardware changes.

## Why rebuild instead of clone

Cloning carries the old machine's driver store, device identifiers, OEM
software, scheduled tasks and accumulated registry state onto different
hardware. The result boots, but the failure modes (driver conflicts, stale
device entries, activation mismatches) appear weeks later. A fresh install plus
a reproducible capture gives roughly 90–95% of the environment with none of
that debt.

## Capture layers

| Layer | Captured by | Restored by |
|---|---|---|
| 1. Software | registry uninstall keys + AppX + `winget export` | `03-Build.ps1` (`winget import`), manual list for the rest |
| 2. App settings | selected `%APPDATA%` / `%LOCALAPPDATA%` files | `03-Build.ps1` before first launch |
| 3. Dev & CLI | `$PROFILE`, Terminal `settings.json`, `.ssh` (private keys opt-in), `.gitconfig`, WSL distro list | `03-Build.ps1`; WSL imported manually from the recorded commands |
| 4. System tweaks | `HKCU` registry exports, user environment variables | `03-Build.ps1 -RestoreRegistry` (opt-in) |
| 5. Personal files | `robocopy /E /Z /MT:16` into the vault | copy back from the vault |

The whole of `%APPDATA%` is never copied: it contains hardware-bound caches and
absolute paths. Layer 2 is a curated list in `Migration.config.psd1`.

The special cases stay inside the same model: desktop `*.lnk` files are
captured with `Patterns`, `C:\Utilities` is a file tree (portable tools are
copied back, never installed), and Stardock Fences contributes its backups
folder plus `HKCU\Software\Stardock\Fences`.

## Phase gates

Each phase has an entry condition and an exit condition. A phase that has not
met its exit condition does not hand over to the next one.

| Phase | Entry | Exit |
|---|---|---|
| Audit | none (read-only) | `cleanup-plan.json` written; every item has Action, Risk, Evidence |
| Capture | plan reviewed | manifest written; every captured file has a SHA256 |
| Build | new PC has Windows + drivers + winget | `build-report.json` with no errors; manual list reviewed |
| Verify | build complete | `verify-report.json` with `GatePassed: true` for this plan |
| Cleanup | gate open | items in quarantine; restore script generated; log written |
| Decommission | new PC used for real work for the retention period | see `DECOMMISSION.md` |

The retention period (default 30 days, `RetentionDays`) is the rollback window.
Nothing is purged before it expires.

Local junk may be cleaned before the new PC exists: `05-Cleanup.ps1 -Mode
Quarantine -AllowUnverified` skips the gate because quarantine is reversible
and every move is logged. `Purge` still requires a passing report.

## Cleanup taxonomy

"Cleanup" is four different jobs. Treating them as one is what makes cleanup
scripts dangerous.

| Kind | Where | When | Reversible |
|---|---|---|---|
| **Decisions** — which apps to drop, which tweaks to keep | plan only | audit | n/a |
| **Junk purge** — old installers, duplicate downloads | old PC, quarantine | before the copy (shrinks it) or at cleanup | yes, restore script |
| **Hardening** — services, scheduled tasks, telemetry | **new PC** | build | yes, `Restore` field per item |
| **Decommission** — sign-outs, license, wipe | old PC | after retention | no — deliberately last |

Two consequences:

1. Disabling services on the old PC before decommissioning is wasted work. The
   plan is generated once and applied on the new PC.
2. Purging junk *before* the tree copy is the only cleanup step that makes the
   migration itself faster. `02-Capture.ps1 -CopyTrees` copies what the manifest
   lists; prune the plan first if you want the copy smaller.

## Rules the implementation enforces

1. A file is quarantinable only if it lives under a configured root and outside
   every deny pattern (`Windows Kits`, `ADK`, `.git`, `node_modules`, `AppData`,
   build output). Denied paths are not scanned, so they can never become the
   "original" of a duplicate either.
2. Duplicate detection is content-only (SHA256 within a size group). Folder
   fingerprints are not used: leaf name plus file count plus byte size flags
   unrelated directories as duplicates.
3. Unmatched software is `Keep`. A deny list is evaluated before any rule, so a
   substring rule cannot catch a tool you actually use.
4. Cleanup requires a passing verify report for the same `PlanId`, produced by
   `04-Verify.ps1`, and a plan generated on the same computer.
5. Registry restore and hardening are opt-in switches, not defaults.
6. Only captured artefacts gate cleanup. Installed applications are reported
   for review; driver packages, OEM utilities and updaters are not expected on
   a fresh install and cannot block the gate.
7. SSH private keys are not captured unless `-IncludePrivateKeys` is passed, so
   an unencrypted vault never holds them.

## Open decisions

These need your answer before the corresponding phase is run for real. The
implementation assumes the default in brackets.

1. **Old PC fate** — sold/donated, kept as a spare, or wiped? [wiped]
2. **Windows licence** — retail (moves to the new PC) or OEM (stays with the
   old hardware)? [no licence action taken; `DECOMMISSION.md` marks it manual]
3. **Vault medium** — an external drive large enough to hold `Downloads` and the
   code trees? [default `D:\MigrationVault`]
4. **Prune before copy** — run `05-Cleanup.ps1 -Mode Quarantine` before
   `02-Capture.ps1 -CopyTrees`, or copy everything and prune at decommission?
   [copy everything; prune later]

## Deliberately not automated

- `wsl --export` / `--import` (multi-GB, interactive).
- Windows activation and licence transfer.
- Account sign-outs and DRM deauthorisation — a script cannot verify them.
- Disk wipe: `Reset-ThisComputer` and BitLocker removal are manual, confirmed
  steps in `DECOMMISSION.md`.
- Driver installation on the new PC.
