# Code transformation samples

Sample legacy automation scripts for the code transformation use case: a coding agent (for
example Cline with an OpenAI-compatible model served through Models as a Service) transforms
them into Ansible, Terraform or Python.

All samples are **synthetic**. They use reserved names and addresses only (`example.com`,
RFC 5737 networks `192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`) and placeholder
passwords such as `CHANGE-ME-...`. **Do not run the legacy scripts on real systems.** They
change system configuration and some of them are destructive by design. Replace or extend
them with your own scripts, free of sensitive content.

The scripts deliberately contain typical legacy patterns: no idempotency (append to config
files, delete and re-create), hard-coded values and credentials, unconditional restarts and
reboots, string replacement instead of templates, deprecated tools (`wmic`,
`Send-MailMessage`, `sshpass`), and steps that have no direct module in the target language.
A good transformation removes these patterns, not just the syntax.

## Catalogue

| ID | File | What it does | Suggested target | Lines | Main challenges |
| --- | --- | --- | --- | --- | --- |
| PS-1 | `legacy/powershell/Set-ServerBaseline.ps1` | Windows Server baseline: features, services, TLS registry hardening, local groups, time, event logs, scheduled task, page file, reboot | Ansible (`ansible.windows`) | 96 | many small tasks; unconditional reboot; `net localgroup`, `schtasks`, WMI |
| PS-2 | `legacy/powershell/Deploy-IisSite.ps1` | IIS deployment: app pool, content from a share, `web.config` placeholders, site and HTTPS binding, health check, rollback | Ansible (`microsoft.iis`, `ansible.windows`) | 110 | rollback logic; certificate lookup; secret in config |
| PS-3 | `legacy/powershell/New-UserOnboarding.ps1` | CSV-driven Active Directory onboarding: account naming, OU and groups per department, home directory ACL, report mail | Ansible (`microsoft.ad`, `ansible.windows`) or Python | 82 | name collision handling; shared initial password; unknown departments |
| NS-1 | `legacy/netsh/configure-network.cmd` | Static IPv4, DNS servers and suffix, management route, NetBIOS and IPv6 off | Ansible (`ansible.windows`) | 73 | no native module for a static IP address; per-site values |
| NS-2 | `legacy/netsh/firewall-rules.cmd` + `firewall-rules.txt` | Firewall profiles, logging, rules from a file (delete and re-add), ICMP, SMB block | Ansible (`ansible.windows.win_firewall_rule`, `win_firewall`) | 53 | rule file to variables; idempotency; profile logging |
| NS-3 | `legacy/netsh/proxy-and-portproxy.cmd` | WinHTTP proxy, port forwarding, URL reservation, TLS certificate binding, firewall, service restart | Ansible (`win_http_proxy` plus idempotent PowerShell) | 47 | portproxy, urlacl and sslcert have no module |
| SH-1 | `legacy/bash/harden-rhel-host.sh` | RHEL hardening: packages, sshd, admin users and keys, firewalld, sysctl, chrony, rsyslog, audit, AIDE, SELinux | Ansible (`ansible.builtin`, `ansible.posix`) | 99 | appends to config files on every run; roles web/db; handlers |
| SH-2 | `legacy/bash/provision-openshift-projects.sh` + `projects.csv` | OpenShift team projects: labels, quota, limit range, RBAC per environment, network policies | Terraform (`hashicorp/kubernetes`) or Ansible (`kubernetes.core`) | 106 | CSV to data structure; delete and re-create quota; prod-specific RBAC |
| SH-3 | `legacy/bash/report-access-logs.sh` + `data/access.log` | Daily access log report: status classes, top URLs and clients, average and P95 response time, hourly CSV, alert mail | Python | 66 | parsing; percentiles; tests; reference output to compare against |
| SH-4 | `legacy/bash/backup-network-configs.sh` + `devices.txt` | Nightly backup of switch and router configs over SSH, diff, rotation, git commit, mail | Ansible (network collections) or Python | 67 | password in script; host key checking off; per-platform commands |

Every sample is below about 1,200 tokens, so a transformation task fits easily into the
context window together with the agent's system prompt and tool definitions.

Results produced with Cline for PS-1, SH-2 and SH-3, with the checks they pass and what is still
to test, are in [`transformed/`](transformed/).

## Transformation briefs

Each brief lists what a good result must handle. Use them as the review checklist.

### PS-1 Windows Server baseline to Ansible

- One task per setting with modules from `ansible.windows`: `win_feature`, `win_service`,
  `win_regedit`, `win_group_membership`, `win_timezone`, `win_scheduled_task`, `win_eventlog`,
  `win_reboot`. No `win_shell` where a module exists.
- Values (features, services, groups, NTP servers, event log sizes) as variables.
- Reboot only when a task requires it (`reboot_required` from `win_feature`), not always.
- `$ErrorActionPreference = "SilentlyContinue"` must not survive: failures must fail the play.
- Page file and power plan have no module in `ansible.windows`: `community.windows.win_pagefile`
  and `community.windows.win_power_plan` exist, otherwise idempotent `win_powershell`.

### PS-2 IIS deployment to Ansible

- `microsoft.iis.web_app_pool` and `microsoft.iis.website` (with bindings and certificate),
  `ansible.windows.win_template` for `web.config` instead of string replacement.
- The database password comes from Ansible Vault or an external secret store, never from the
  playbook.
- Backup, health check (`ansible.windows.win_uri` with `until`/`retries`) and rollback with
  `block`/`rescue`.
- Environment-specific values (host header, database server) in inventory or group variables.

### PS-3 Active Directory onboarding to Ansible or Python

- `microsoft.ad.user`, `microsoft.ad.group` or `microsoft.ad.membership`; home directory with
  `ansible.windows.win_file` and `win_acl`.
- No shared initial password: generate one per user, or use a temporary password from a secret
  store, and force a change at first logon.
- Keep the account naming rule (first letter plus last name, 20 characters, collision suffix)
  and test it, including names with hyphens.
- Unknown departments (see the `Finance` row in `data/new-users.csv`) are reported, not
  silently skipped.

### NS-1 Network configuration to Ansible

- `ansible.windows.win_dns_client` for DNS servers, `ansible.windows.win_route` for the static
  route.
- There is no native module for a static IPv4 address: expect `ansible.windows.win_dsc` with a
  DSC resource (for example from NetworkingDsc) or an idempotent `win_powershell` task that
  checks the current state first and reports `changed` correctly.
- Site A and site B values as variables; the interface identified by name or MAC as a
  variable, not hard-coded.
- `wmic` replaced (deprecated).

### NS-2 Firewall rules to Ansible

- `ansible.windows.win_firewall_rule` (recent `ansible.windows` releases; older execution
  environments have it as `community.windows.win_firewall_rule`) and
  `ansible.windows.win_firewall`. Use the collection that your execution environment ships.
- The rule file becomes a variable list; no delete and re-add.
- The SMB block rule's address ranges are kept exactly.
- Profile logging settings: check whether a module covers them, otherwise idempotent PowerShell.

### NS-3 Proxy, port forwarding and certificate binding to Ansible

- `ansible.windows.win_http_proxy` for the WinHTTP proxy (with the bypass list).
- `netsh interface portproxy`, `netsh http add urlacl` and `netsh http add sslcert` have no
  module: idempotent `win_powershell` or `win_command` with a state check, and `changed_when`.
- The certificate thumbprint as a variable (it changes on renewal).
- Service restart only when something changed (handler).

### SH-1 RHEL hardening to Ansible

- `ansible.builtin.dnf`, `lineinfile` or `template` for `sshd_config` (validated with
  `sshd -t`), `ansible.builtin.user`, `ansible.posix.authorized_key`, `ansible.posix.firewalld`,
  `ansible.posix.sysctl`, `ansible.posix.selinux`.
- Re-running the playbook changes nothing (the script appends to `sshd_config`,
  `/etc/sysctl.conf`, `chrony.conf`, `/etc/crontab` and the audit rules on every run).
- Restarts through handlers; roles `web`, `db`, `plain` as group variables or tags.
- Consider whether `NOPASSWD` sudo should be kept and say so.
- Suggest the RHEL system roles (`timesync`, `firewall`, `selinux`, `sshd`) where they fit.

### SH-2 OpenShift projects to Terraform or Ansible

- Terraform: `kubernetes_namespace_v1`, `kubernetes_resource_quota_v1`,
  `kubernetes_limit_range_v1`, `kubernetes_role_binding_v1`, `kubernetes_network_policy_v1`,
  driven by a variable or `csvdecode()` with `for_each`.
- Ansible alternative: `kubernetes.core.k8s` with templates and a loop.
- The prod rule (group gets `edit` instead of `admin`, `ops-oncall` gets `view`) is kept.
- Note the difference between an OpenShift project (`oc new-project`, project template) and a
  plain namespace, and how display name and description are set.
- Look for the bug in the quota: `limits.memory` equals `requests.memory` while `limits.cpu`
  is doubled. Keep it or fix it, but say which.

### SH-3 Access log report to Python

- Standard library only (`argparse`, `gzip`, `collections`, `csv`, `statistics` or own
  percentile), or justify extra packages.
- Same results as the script for `data/access.log`: compare with
  `data/expected-2026-12-08/summary.txt` and `hourly.csv`.
  Legacy run: `bash report-access-logs.sh ./data 2026-12-08` (writes to
  `/var/tmp/access-report-2026-12-08`, tries to send mail because the sample's 5xx rate is
  2.5 %, above the 2 % threshold).
- Unit tests (`pytest`) for parsing, percentile and the hourly aggregation.
- Mail sending replaced by a pluggable notifier or left out with a clear interface.
- Malformed lines are counted, not fatal.

### SH-4 Network config backup to Ansible or Python

- Ansible: `cisco.ios.ios_config` / `cisco.nxos.nxos_config` with `backup: true`, or
  `ansible.netcommon.cli_command`, `junipernetworks.junos.junos_command`; inventory with
  `ansible_network_os` per device.
- Python alternative: Netmiko or Scrapli.
- No password in code: Vault or SSH keys; host key checking stays on (known hosts managed).
- Diff, rotation and git commit kept; failures reported per device.

## Running a transformation with Cline

1. Open this repository (or a copy with only the `legacy/` folder) in the workspace.
2. Select the model in Cline (OpenAI Compatible provider, MaaS endpoint, personal API key).
3. Start one task per sample with a prompt like the one below. Ask for a plan first
   (Plan mode), then let the agent write the files (Act mode).
4. Run the checks in the workspace and review the result with the brief above.

Prompt template:

```text
Transform legacy/powershell/Set-ServerBaseline.ps1 into an Ansible playbook.

Requirements:
- Write the result to transformed/ps-1/ (playbook, inventory example, group_vars, README).
- Use modules from ansible.windows wherever possible. Use win_powershell only where no module
  exists, and make those tasks idempotent with correct changed reporting.
- Move all environment-specific values into variables. No secrets in files: use Ansible Vault
  references.
- Keep the behaviour of the script. List every behaviour you changed on purpose and why,
  and every step you could not transform.
- First explain your plan and the mapping from script sections to tasks, then implement.
- Finish by running ansible-lint and ansible-playbook --syntax-check and fix the findings.
```

For Terraform targets replace the last line with `terraform fmt` and `terraform validate`;
for Python with `ruff check` and `pytest`.

## Review criteria

There is no hard quality criterion. Review each result qualitatively:

| Criterion | Question |
| --- | --- |
| Functional equivalence | Does the result do everything the script did, and are deliberate changes listed? |
| Idempotency | Does a second run report no changes? |
| Native modules | Are modules used instead of shell commands where they exist? |
| Parameters | Are environment values variables, with sensible defaults and documentation? |
| Secrets | Are credentials removed from code and taken from a secret store? |
| Error handling | Do failures stop the run with a clear message; is rollback handled where the script had it? |
| Checks | Do the linters and syntax checks pass; does `--check` mode work? |
| Explanation | Did the agent explain the mapping and flag steps without a direct equivalent? |

## Tools in the workspace (to check)

The checks need `ansible-lint`, `ansible-core` with the collections named above, `terraform`
(or OpenTofu), `ruff` and `pytest` in the development workspace. In an air-gapped environment
they must come from an internal mirror or a prepared workspace image. If the workspaces run on a
CPU architecture other than x86_64, check that a build of each tool is available for it. The legacy scripts themselves are never
executed in the workspace, except SH-3 against its sample log.
