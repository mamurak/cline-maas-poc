terraform {
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.0"
    }
  }
}

provider "kubernetes" {
  config_path = var.kubeconfig_path
}

locals {
  projects_csv = csvdecode(file("${path.module}/projects.csv"))

  projects = {
    for p in local.projects_csv : p.name => {
      team_group  = p.team_group
      environment = p.environment
      cpu         = p.cpu
      memory      = p.memory
      pods        = p.pods
    }
  }

  network_policies = flatten([
    for name, p in local.projects : [
      {
        id           = "${name}-default-deny"
        namespace    = name
        policy_name  = "default-deny"
        pod_selector = {}
        policy_types = ["Ingress"]
        ingress      = []
      },
      {
        id           = "${name}-allow-same-namespace"
        namespace    = name
        policy_name  = "allow-same-namespace"
        pod_selector = {}
        policy_types = ["Ingress"]
        ingress = [{
          from = [{ pod_selector = {} }]
        }]
      },
      {
        id           = "${name}-allow-from-ingress"
        namespace    = name
        policy_name  = "allow-from-ingress"
        pod_selector = {}
        policy_types = ["Ingress"]
        ingress = [{
          from = [{
            namespace_selector = {
              match_labels = {
                "kubernetes.io/metadata.name" = var.ingress_namespace
              }
            }
          }]
        }]
      },
      {
        id           = "${name}-allow-from-monitoring"
        namespace    = name
        policy_name  = "allow-from-monitoring"
        pod_selector = {}
        policy_types = ["Ingress"]
        ingress = [{
          from = [{
            namespace_selector = {
              match_labels = {
                "kubernetes.io/metadata.name" = var.monitoring_namespace
              }
            }
          }]
        }]
      }
    ]
  ])
}

# Namespace creation (OpenShift Project)
resource "kubernetes_namespace_v1" "project" {
  for_each = local.projects

  metadata {
    name = each.key
    labels = {
      environment = each.value.environment
      team        = each.value.team_group
    }
    annotations = {
      "openshift.io/display-name" = "${each.key} (${each.value.environment})"
      "openshift.io/description"  = "Team ${each.value.team_group}"
    }
  }
}

# Resource Quota
resource "kubernetes_resource_quota_v1" "quota" {
  for_each = local.projects

  metadata {
    name      = "team-quota"
    namespace = kubernetes_namespace_v1.project[each.key].metadata[0].name
  }

  spec {
    hard = {
      "requests.cpu"    = each.value.cpu
      "requests.memory" = each.value.memory
      "limits.cpu"      = "${tonumber(each.value.cpu) * 2}"
      "limits.memory"   = each.value.memory # Keeping the bug as requested: limits.memory == requests.memory
      "pods"            = each.value.pods
    }
  }
}

# Limit Range
resource "kubernetes_limit_range_v1" "defaults" {
  for_each = local.projects

  metadata {
    name      = "defaults"
    namespace = kubernetes_namespace_v1.project[each.key].metadata[0].name
  }

  spec {
    limit {
      type = "Container"
      default = {
        cpu    = "500m"
        memory = "512Mi"
      }
      default_request = {
        cpu    = "100m"
        memory = "256Mi"
      }
    }
  }
}

# RBAC: Primary Group Role
resource "kubernetes_role_binding_v1" "group_binding" {
  for_each = local.projects

  metadata {
    name      = "group-binding"
    namespace = kubernetes_namespace_v1.project[each.key].metadata[0].name
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = each.value.environment == "prod" ? "edit" : "admin"
  }

  subject {
    kind      = "Group"
    name      = each.value.team_group
    api_group = "rbac.authorization.k8s.io"
  }
}

# RBAC: Ops oncall (Prod only)
resource "kubernetes_role_binding_v1" "ops_binding" {
  for_each = { for k, v in local.projects : k => v if v.environment == "prod" }

  metadata {
    name      = "ops-binding"
    namespace = kubernetes_namespace_v1.project[each.key].metadata[0].name
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "view"
  }

  subject {
    kind      = "Group"
    name      = "ops-oncall"
    api_group = "rbac.authorization.k8s.io"
  }
}

# Network Policies
resource "kubernetes_network_policy_v1" "policy" {
  for_each = { for p in local.network_policies : p.id => p }

  metadata {
    name      = each.value.policy_name
    namespace = each.value.namespace
  }

  spec {
    pod_selector {
      match_labels = each.value.pod_selector
    }
    policy_types = each.value.policy_types

    dynamic "ingress" {
      for_each = each.value.ingress
      content {
        dynamic "from" {
          for_each = ingress.value.from
          content {
            dynamic "pod_selector" {
              for_each = lookup(from.value, "pod_selector", null) != null ? [from.value.pod_selector] : []
              content {
                match_labels = pod_selector.value
              }
            }
            dynamic "namespace_selector" {
              for_each = lookup(from.value, "namespace_selector", null) != null ? [from.value.namespace_selector] : []
              content {
                match_labels = namespace_selector.value.match_labels
              }
            }
          }
        }
      }
    }
  }
}
