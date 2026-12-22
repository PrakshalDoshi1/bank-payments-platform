variable "kubeconfig" {
  description = "Path to the kubeconfig file"
  type        = string
  default     = "~/.kube/config"
}

variable "kube_context" {
  description = "Cluster to install into. Has no default, so that nothing lands in the wrong cluster."
  type        = string
}

variable "gitops" {
  description = "Install Argo CD and Kyverno. Turned off for quick local tests."
  type        = bool
  default     = true
}

variable "argocd_chart" {
  description = "Pinned Argo CD chart"
  type        = string
  default     = "https://github.com/argoproj/argo-helm/releases/download/argo-cd-10.20.12/argo-cd-10.20.12.tgz"
}

variable "kyverno_chart" {
  description = "Pinned Kyverno chart"
  type        = string
  default     = "https://kyverno.github.io/kyverno/kyverno-3.10.0.tgz"
}
