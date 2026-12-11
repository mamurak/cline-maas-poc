# Windows Server Baseline Transformation (PS-1)

This Ansible playbook transforms the legacy `Set-ServerBaseline.ps1` PowerShell script into a modern, idempotent configuration management process.

## Mapping from Script to Ansible

| Script Section | Ansible Task / Module | Note |
| --- | --- | --- |
| Features installation | `ansible.windows.win_feature` | Used `baseline_features_install` and `baseline_features_remove` variables. |
| Service disabling | `ansible.windows.win_service` | Used `baseline_services_disable` variable. |
| W32Time configuration | `ansible.windows.win_service` & `ansible.windows.win_powershell` | Configuration of NTP servers requires `win_powershell` as no native module exists. |
| TLS Registry Hardening | `ansible.windows.win_regedit` | Used `product` filter to apply multiple registry keys per protocol. |
| LLMNR / Legal Notice | `ansible.windows.win_regedit` | Direct mapping to registry keys. |
| Local Groups | `ansible.windows.win_group_membership` | Replaced `net localgroup` with a native module. |
| Time Zone | `ansible.windows.win_timezone` | Direct mapping to `tzutil`. |
| Power Plan | `community.windows.win_power_plan` | Replaced `powercfg` with a community module. |
| Event Log Sizes | `ansible.windows.win_eventlog` | Replaced `wevtutil` with a native module. |
| Cleanup Task | `ansible.windows.win_scheduled_task` | Replaced `schtasks` with a native module. |
| Page File | `community.windows.win_pagefile` | Replaced WMI calls with a community module. |
| Reboot | `ansible.windows.win_reboot` | Conditional reboot at the end of the playbook based on changes. |

## Deliberate Changes and Omissions

- **Conditional Reboot**: The original script performs an unconditional reboot at the end. The playbook only reboots if `win_feature` reports that a reboot is required, or if the page file or SCHANNEL protocol settings were changed.
- **Idempotency**: All tasks are now idempotent. For example, NTP configuration is checked against the registry before applying changes.
- **Error Handling**: `$ErrorActionPreference = "SilentlyContinue"` was removed. Ansible naturally fails the play if a task fails.
- **Logging**: Manual logging to `C:\Temp\baseline_*.log` was removed in favor of Ansible's own logging.
- **Scheduled Task**: The original script deleted and recreated the cleanup task. This is replaced by `ansible.windows.win_scheduled_task` with `state: present` for better idempotency.

## Implementation Details

### `win_powershell` Usage
The following steps use `ansible.windows.win_powershell`:
- **Configure NTP servers**: Used to set the manual peer list and verify the current configuration via the registry, as no native Ansible module provides this specific functionality.

### Ansible Vault
Sensitive credentials (like `ansible_password`) are stored using Ansible Vault. Since `group_vars/all/main.yml` already contains the baseline variables, put the encrypted `vault_windows_admin_password` in a separate vault file, for example `group_vars/all/vault.yml`.

1. Create a file named `group_vars/all/vault.yml`.
2. Use the following command to encrypt the password:
   ```bash
   ansible-vault encrypt_string 'your_password_here' --name 'vault_windows_admin_password'
   ```
3. Paste the resulting encrypted string into `group_vars/all/vault.yml`.

## Verification

The playbook was verified with:
- `ansible-lint`
- `ansible-playbook --syntax-check`

**Note**: This playbook has not been run against a live Windows host.
