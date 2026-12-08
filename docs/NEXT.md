# Next steps: transfer sizing and test plan

Version: **0.2.3**
Updated: 2026-12-08 CST

This is the working checklist for the migration itself. Sizes were measured on
this PC on 2026-12-08; re-measure after cleanup, because the numbers move.

## 1. How much has to move

| Item | Files | Size | Required |
|---|---:|---:|---|
| Documents | 1,375 | 25.4 GB | yes |
| Videos | 150 | 26.3 GB | optional (`MustCarry = $false`) |
| Music | 486 | 5.4 GB | optional (`MustCarry = $false`) |
| Pictures | 2,677 | 3.9 GB | yes |
| `C:\git_root` | 1,763 | 1.8 GB | yes |
| `C:\Utilities` (portable) | 3,720 | 1.4 GB | yes |
| Desktop (incl. 182 shortcuts; plus 40 on the public desktop) | 196 | < 1 MB | yes |
| Fences backups | 39 | 10 MB | yes |
| Profiles, Terminal, VS Code, `.gitconfig`, `.ssh` | ~10 | ~5 MB | yes |
| Registry exports, manifests, logs | - | ~5 MB | yes |
| **Vault subtotal** | **~10,400** | **~64.1 GB** | |
| Vault without Videos and Music | | ~32.4 GB | |
| **Total to transfer** | | **~64.1 GB** | |

WSL is out of scope here: the distro is exported and imported separately with
`wsl --export` / `wsl --import`, not carried in the vault. Its disk image is
25.9 GB on this PC, so plan for it on its own media if it moves at the same
time.

Media:

- **128 GB USB 3 SSD** is the comfortable choice: ~119 GB usable, 64 GB of data
  leaves ~55 GB free.
- **64 GB USB 3 SSD** is enough only if Videos and Music are skipped (~32.4 GB).
- **256 GB** only if the quarantine also lives on the same disk. Quarantine
  staging can add up to the plan size (~60 GB), and that data must not travel
  with the vault.
- Format NTFS and enable BitLocker. The vault holds configuration, registry
  exports and personal files; an unencrypted disk loses everything if it is
  lost. Keep the recovery key off the disk.
- exFAT works if you need macOS access, but BitLocker To Go plus NTFS is the
  simpler path on Windows only.

If quarantine and vault share one disk, purge the quarantine **before** the
vault is copied, or use two disks. Transferring a quarantine copies the junk
you just removed.

## 2. Before starting

- [ ] Open an elevated PowerShell 5.1 or PowerShell 7 session on the old PC.
- [ ] Have the target disk attached, NTFS, BitLocker on, recovery key saved
      somewhere else.
- [ ] Confirm free space: vault estimate + 20 % headroom (`~80 GB`).
- [ ] Close browsers, Office, Steam and anything that locks profile files.
- [ ] `git -C C:\git_root status` in every repository you care about, and push
      or stash uncommitted work. `-CopyTrees` copies whatever is on disk,
      including half-finished state.

## 3. Phase A - audit (old PC, read-only)

- [ ] Full duplicate scan, no shortcuts:

      ```powershell
      .\bin\01-Audit.ps1
      ```

      Expect a longer run (hashing) and a larger `cleanup-plan.json` than the
      `-SkipDuplicates` runs used during development.

- [ ] Open `SoftwareInventory\audit-report.txt` and `cleanup-plan.json`.
- [ ] Check the quarantine section item by item. Anything you do not want
      touched: delete that item from the JSON, or set `"Action": "Keep"`.
- [ ] Confirm nothing under `C:\Utilities` or `C:\git_root` is proposed.
- [ ] Preview, with no changes made:

      ```powershell
      .\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -Mode Preview
      ```

      Every line should read `ok`. `UNSAFE` means the item is outside the
      configured roots and will be skipped, not moved.

**Stop if** the plan proposes files you do not recognize as junk. Do not
quarantine a plan you have not read.

## 4. Phase B - cleanup (optional, before capture)

- [ ] Dry run:

      ```powershell
      .\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -Mode Quarantine -AllowUnverified -WhatIf
      ```

- [ ] Real run:

      ```powershell
      .\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -Mode Quarantine -AllowUnverified
      ```

- [ ] Confirm the run folder contains `quarantine-log.json` and
      `Restore-Quarantine.ps1`.
- [ ] Spot-check one restore: run the generated script in a test folder first,
      or move one file back by hand.
- [ ] Leave the quarantine in place for `RetentionDays` (30). Do not purge
      until the new PC has passed verification.

`-AllowUnverified` exists because quarantine is reversible and this cleanup
runs before the new PC exists. `Purge` still refuses without a verify report.

## 5. Phase C - capture (old PC)

- [ ] Capture everything, including trees:

      ```powershell
      .\bin\02-Capture.ps1 -Vault X:\MigrationVault -CopyTrees
      ```

- [ ] Read the manifest summary in the console:
      `config files: N/M; registry keys: N/M; trees copied: N/M`.

- [ ] Open `X:\MigrationVault\manifests\capture-manifest.json` and confirm:
      - `FileTrees` entries show `Copied: true` and sensible `FileCount`;
      - `ConfigFiles` shows the shortcut and Fences entries as captured;
      - the SSH entry is captured but contains no `id_*` private keys.

- [ ] Compare `X:\MigrationVault` size with the estimate above. A large gap
      means a tree was skipped or a deny pattern is too broad.

WSL is not captured by the pipeline and not part of this vault; handle it with
its own `wsl --export` / `wsl --import` outside this checklist.

## 6. Phase D - copy to the transfer disk

- [ ] Mirror the vault onto the transfer disk (or use the vault disk itself if
      it is the removable one):

      ```powershell
      robocopy X:\MigrationVault Y:\MigrationVault /E /Z /R:2 /W:2 /MT:16 /NP
      ```

      Exit codes 0-7 are success; 8 or higher is a failure. Check the summary.

- [ ] Compare file counts on both sides:

      ```powershell
      (Get-ChildItem X:\MigrationVault -File -Recurse -Force).Count
      (Get-ChildItem Y:\MigrationVault -File -Recurse -Force).Count
      ```

- [ ] Eject cleanly, and keep the old PC untouched until Phase F passes.

## 7. Phase E - build the new PC

- [ ] Install Windows, then chipset, GPU, network and storage drivers.
- [ ] Sign in, let Windows Update finish, reboot.
- [ ] Attach the transfer disk; confirm BitLocker unlocks.
- [ ] Install applications from the exported winget list:

      ```powershell
      .\bin\03-Build.ps1 -Vault Y:\MigrationVault -WhatIf
      .\bin\03-Build.ps1 -Vault Y:\MigrationVault
      ```

- [ ] Check `SoftwareInventory\build-report.json` and
      `manual-install-list.csv`; install by hand whatever winget did not cover.
- [ ] Restore configuration (profiles, Terminal, VS Code, `.gitconfig`, `.ssh`,
      shortcuts, Fences backups):

      ```powershell
      .\bin\03-Build.ps1 -Vault Y:\MigrationVault
      ```

      Existing files are kept unless `-Force` is passed.
- [ ] Portable tools: copy `Y:\MigrationVault\trees\Utilities` back to
      `C:\Utilities`. Nothing is installed or registered.
- [ ] Fences: install and activate Fences, copy the captured
      `%APPDATA%\Stardock\Fences\Backups` back into place, then
      `Configure Fences... > Layout > Restore Snapshot`.
- [ ] Registry, only after the restore above:

      ```powershell
      .\bin\03-Build.ps1 -Vault Y:\MigrationVault -RestoreRegistry
      ```

      Sign out and back in afterwards.
- [ ] Optional hardening, new PC only:

      ```powershell
      .\bin\03-Build.ps1 -Vault Y:\MigrationVault -ApplyHardening
      ```

- [ ] WSL: import the distro separately, outside this vault.

## 8. Phase F - verify the gate (new PC)

- [ ] Run verification against the plan from Phase A:

      ```powershell
      .\bin\04-Verify.ps1 -Vault Y:\MigrationVault -Plan .\SoftwareInventory\cleanup-plan.json
      ```

- [ ] Open `SoftwareInventory\verify-report.json` and confirm
      `"GatePassed": true`, `MustCarryTotal` equals `MustCarryVerified`, and no
      `Mismatch` or `Missing` on a required item.

- [ ] Spot-check by hand: a document, a photo, a profile, a shortcut, a
      Terminal setting, a Fences snapshot.

- [ ] Only now, on the old PC, purge the quarantine once the retention period
      has passed:

      ```powershell
      .\bin\05-Cleanup.ps1 -Plan .\SoftwareInventory\cleanup-plan.json -VerifyReport .\SoftwareInventory\verify-report.json -Mode Purge
      ```

## 9. Phase G - decommission the old PC

- [ ] Follow `docs/DECOMMISSION.md`.
- [ ] Wipe the disks, or keep them stored offline.
- [ ] Keep the transfer disk until the new PC has run for a week.

## 10. Known gaps

These were never executed during development, so expect to be the first:

- [ ] `-CopyTrees` (robocopy) has never actually run. Watch the first capture
      for errors; exit codes 8+ are reported but the tree is still recorded.
- [ ] `03-Build.ps1` has never run, because it installs software.
- [ ] `-Mode Purge` has never run.
- [ ] The Fences restore has never been performed on a second machine.
- [ ] WSL export and import are outside this checklist and untested here.

Rules that will not change:

- A plan is bound to the computer that generated it; a plan from another PC is
  refused.
- The gate covers captured artefacts only. Applications are reported for
  review and never block cleanup.
- Quarantine never deletes; only `Purge` does, after `RetentionDays`.
