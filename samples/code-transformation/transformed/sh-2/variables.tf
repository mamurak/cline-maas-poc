variable "kubeconfig_path" {
  type        = string
  description = "Path to the kubeconfig file"
  default     = "~/.kube/config"
}

variable "ingress_namespace" {
  type        = string
  description = "The namespace of the OpenShift ingress controller"
  default     = "openshift-ingress"
}

variable "monitoring_namespace" {
  type        = string
  description = "The namespace of the OpenShift monitoring stack"
  default     = "openshift-monitoring"
}
