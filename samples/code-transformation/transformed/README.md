# Transformed samples

Results of the code transformation use case for a representative subset of the catalogue: one
sample per target language. The code in the sample folders was written by Cline, not by hand.

| ID | Legacy script | Target | Checks that pass |
| --- | --- | --- | --- |
| PS-1 | `legacy/powershell/Set-ServerBaseline.ps1` | Ansible (`ansible.windows`, `community.windows`) | `ansible-lint` (profile `production`), `ansible-playbook --syntax-check` |
| SH-2 | `legacy/bash/provision-openshift-projects.sh` | Terraform (`hashicorp/kubernetes`) | `terraform fmt -check`, `terraform validate` |
| SH-3 | `legacy/bash/report-access-logs.sh` | Python (standard library, `pytest`) | `ruff check`, `pytest` (7 tests), output identical to `legacy/bash/data/expected-2026-12-08/` |

## How the results were produced

- Client: Cline CLI 3.0.76 in an OpenShift Dev Spaces workspace, run headless with one task per
  sample. It used the provider settings of the Cline extension in the same workspace.
- Model: Gemma 4 31B (FP8) through the MaaS endpoint, using the OpenAI Compatible provider and
  a personal API key.
- Prompts: the template in [`../README.md`](../README.md#running-a-transformation-with-cline),
  extended with "read the brief for this sample and satisfy every point of it". All prompts,
  including the review follow-ups, are in [`prompts/`](prompts/).
- Review: each result was reviewed against its brief and the review criteria in
  [`../README.md`](../README.md#review-criteria). Review findings went back to Cline as new
  tasks, the way a developer would iterate. PS-1 and SH-3 took three rounds, SH-2 took two.
- Tools in the workspace: ansible-core 2.19 with `ansible.windows` 3.9, `community.windows` 3.3
  and `kubernetes.core` 7.0, ansible-lint 26.11, terraform 1.17, ruff 0.17, pytest 9.

## Not verified (to test)

- **PS-1:** run against a Windows Server test host with `--check`, then for real, then a second
  time. Expected result: the second run reports no changes, and a reboot happens only after
  feature, page file or SCHANNEL changes.
- **SH-2:** `terraform plan` and `apply` against a test cluster, then `plan` again. Expected
  result: four namespaces with quota, limit range, role bindings and network policies; the
  second `plan` shows no changes. Read the README in `sh-2/` about projects and namespaces first.
- **SH-3:** run against your own access logs. Expected result: the same numbers as the legacy
  script for the same day.

Do not run any of these against production systems. Like the legacy samples, the transformed
code is synthetic and uses placeholder values only.
