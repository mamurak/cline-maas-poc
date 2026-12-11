# OpenShift Projects Provisioning via Terraform

This Terraform configuration transforms the legacy `provision-openshift-projects.sh` script into a declarative infrastructure-as-code setup.

## Mapping from Bash to Terraform

| Bash Section | Terraform Resource | Notes |
| :--- | :--- | :--- |
| `oc new-project` | `kubernetes_namespace_v1` | Uses `openshift.io/display-name` and `openshift.io/description` annotations. |
| `oc label` | `kubernetes_namespace_v1.metadata.labels` | Labels for environment and team. |
| `oc create quota` | `kubernetes_resource_quota_v1` | Resource quotas per project. |
| `LimitRange` | `kubernetes_limit_range_v1` | Default limits and requests for containers. |
| `oc adm policy` | `kubernetes_role_binding_v1` | Handles group roles based on environment (admin for dev, edit for prod). |
| `NetworkPolicy` | `kubernetes_network_policy_v1` | Implements default-deny, allow-same-namespace, and allow from ingress/monitoring. |

## Behaviors Changed/Preserved

- **Quota Bug**: The original script had a potential bug where `limits.memory` was equal to `requests.memory`, whereas `limits.cpu` was double the `requests.cpu`. I have **preserved** this behavior to maintain functional equivalence with the legacy script.
- **Idempotency**: Replaced the `oc delete quota` then `oc create quota` pattern with a declarative `kubernetes_resource_quota_v1` resource, ensuring idempotency.
- **RBAC Logic**: Preserved the conditional logic:
  - Non-prod environments: `admin` role for the team group.
  - Prod environments: `edit` role for the team group, and `view` role for `ops-oncall`.
- **Role Binding Naming**: The role bindings are given explicit names (`group-binding`, `ops-binding`) instead of the auto-generated names produced by `oc adm policy`. Consequently, existing bindings created by the original script will not be automatically adopted by Terraform and must be manually imported or removed.

## OpenShift Project vs Kubernetes Namespace

It is important to note that this configuration uses `kubernetes_namespace_v1` instead of `oc new-project`.

### Key Differences
- `oc new-project` triggers the OpenShift project request process and applies the cluster's project template, which may automatically create default objects such as quotas, limit ranges, or network policies. `kubernetes_namespace_v1` creates a plain namespace and does not trigger these processes.
- `oc new-project` automatically makes the requesting user an administrator of the new project. `kubernetes_namespace_v1` does not.

### Implementation Details
- **Display Name & Description**: In this configuration, the OpenShift display name and description are set using the `openshift.io/display-name` and `openshift.io/description` annotations on the namespace.

### Platform Team Considerations
Platform teams should review any customized project templates in the cluster. Since `kubernetes_namespace_v1` bypasses the project template, any default resources that were previously provided by the template must now be explicitly defined in Terraform (as done here with quotas, limit ranges, and network policies) to avoid missing configurations or conflicts.

## Dropped Steps

The following steps from the original script were intentionally dropped:
- `oc whoami`: Login checks are handled by the Terraform provider's authentication.
- `sleep 3`: Not necessary in a declarative state-based system.

## Usage

1. Install Terraform.
2. Ensure you have a valid kubeconfig.
3. Configure `terraform.tfvars` based on `terraform.tfvars.example`.
4. Run `terraform init`, `terraform plan`, and `terraform apply`.
