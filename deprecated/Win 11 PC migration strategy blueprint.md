Strategy : The "Reproducible PC" Blueprint (Recommended)

Instead of moving the fragile OS core, you install a fresh copy of Windows 11 on the new PC and reconstruct your exact environment on top of it. This avoids all driver conflicts while restoring \~90–95% of your setup.

| Layer | What to Capture | How to Back Up & Restore |
| ----- | ----- | ----- |
| **1\. Software Inventory** | Installed apps \+ non-winget installers | Run winget export \-o apps.json \--include-versions AND export a full registry list of installed programs (Get-ItemProperty HKLM:\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\\*) so you have a checklist for apps winget misses. |
| **2\. App Settings & State** | Browser profiles, IDE configs, tool settings | Back up selective %APPDATA% (Roaming) and %LOCALAPPDATA% folders *after* installing the apps on the new PC. Avoid copying the entire AppData folder blindly, as it contains hardware-specific caches and broken paths. |
| **3\. Dev & CLI Environments** | PowerShell profiles, SSH keys, WSL distros | Copy \$PROFILE and terminal settings.json; migrate SSH config/known\_hosts (and generate fresh keys or fix ACLs); export/import WSL distros natively via wsl \--export and wsl \--import. |
| **4\. System Tweaks & Registry** | Custom shortcuts, Explorer tweaks, env vars | Export specific registry branches (reg export HKCU\\Software\\...) and user/system Environment Variables rather than full registry hives. |
| **5\. Personal Files** | Documents, Desktop, local projects | Use robocopy (e.g., /E /Z /MT:16) to an external drive to preserve timestamps and folder structures cleanly. |

**Practical Execution Order on the New PC**

1. **Install Windows 11** and run Windows Update \+ motherboard chipset/GPU drivers first.  
2. **Run winget import \-i apps.json** to bulk-install your core software stack.  
3. **Install missed apps manually** using your full software audit list.  
4. **Restore configs while apps are closed**—copy over your saved AppData sub-folders, PowerShell/Terminal configs, and WSL archives *before* launching the newly installed apps so they adopt your old settings immediately.