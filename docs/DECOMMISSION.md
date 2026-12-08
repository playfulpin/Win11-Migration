# Decommission checklist — old PC

Run this **only after**:

- `04-Verify.ps1` reported `GatePassed: true` for the current plan,
- the new PC has done real work for the retention period (default 30 days),
- `05-Cleanup.ps1 -Mode Purge` has removed quarantined junk.

Order matters: accounts and licences first, data last, wipe very last. Once the
disk is wiped, nothing here can be undone.

Version: **0.2.1**

## 1. Final capture

- [ ] `.\bin\02-Capture.ps1 -Vault E:\MigrationVault -CopyTrees` has run after
      the last change on the old PC.
- [ ] `.\bin\04-Verify.ps1 -Vault E:\MigrationVault -Plan .\SoftwareInventory\cleanup-plan.json`
      still passes.
- [ ] WSL distros exported with the commands in `<vault>\wsl\export-commands.txt`
      and imported on the new PC.

## 2. Accounts and licences

- [ ] Sign out of the Microsoft account: **Settings → Accounts → Access work or
      school → Disconnect** (or **Email & accounts → Remove**).
- [ ] Remove the device from **account.microsoft.com → Devices**.
- [ ] If the PC is domain/Entra joined: remove the device object in Entra ID /
      Intune (an administrator is required).
- [ ] Deauthorise per-app licences that count devices:
      Adobe (sign out in the Creative Cloud app), JetBrains (revoke the seat on
      account.jetbrains.com), Steam (authorised devices), iTunes/Apple,
      Microsoft Store (10-device limit).
- [ ] Revoke password-manager and browser trusted devices.
- [ ] **Windows licence:** if it is a retail licence that is moving to the new
      PC, confirm the new PC is activated *before* wiping. An OEM licence cannot
      move and needs no action.

## 3. Data

- [ ] Confirm the vault copy of `Desktop`, `Documents`, `Pictures`, `Videos`,
      `Music` and code trees exists and opens.
- [ ] Keep the vault for at least one more retention period. It is the only
      copy of anything that was not restored.

## 4. Disk

- [ ] If BitLocker is on, suspend or remove it: `manage-bde -status`, then
      `manage-bde -off C:`. A suspended protector plus a reset can strand the
      disk mid-wipe.
- [ ] Unlink cloud-synced folders (OneDrive) so a reset does not try to sync.
- [ ] Reset: **Settings → System → Recovery → Reset this PC → Remove everything**.
      Choose **Remove files and clean the drive** when the PC leaves your
      possession.
- [ ] If the disk is not encrypted and the PC is being sold, use a vendor wipe
      tool or physically destroy the disk. A reset alone is not a secure erase.

## 5. Hand-over evidence

- [ ] Record the date, the plan id, the verify report path and the wipe method
      in the delivery notes for this migration.
- [ ] Remove the old PC from your password manager, backup jobs, monitoring and
      any `known_hosts` entries on other machines.
