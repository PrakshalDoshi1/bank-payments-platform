terraform {
  required_version = ">= 1.9"
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
  }
}

provider "kubernetes" {
  config_path    = pathexpand(var.kubeconfig)
  config_context = var.kube_context
}

provider "helm" {
  kubernetes = {
    config_path    = pathexpand(var.kubeconfig)
    config_context = var.kube_context
  }
}

locals {
  # "restricted" is the strictest built-in Kubernetes pod security level.
  namespaces = {
    payments   = { pods = "20", memory = "6Gi" }
    monitoring = { pods = "10", memory = "3Gi" }
    openbao    = { pods = "3", memory = "1Gi" }
  }
}

resource "kubernetes_namespace_v1" "this" {
  for_each = local.namespaces

  metadata {
    name = each.key
    labels = {
      "pod-security.kubernetes.io/enforce" = "restricted"
      "pod-security.kubernetes.io/warn"    = "restricted"
    }
  }
}

resource "kubernetes_resource_quota_v1" "this" {
  for_each = local.namespaces

  metadata {
    name      = "limits"
    namespace = kubernetes_namespace_v1.this[each.key].metadata[0].name
  }
  spec {
    hard = {
      pods            = each.value.pods
      "limits.memory" = each.value.memory
    }
  }
}

resource "helm_release" "argocd" {
  count = var.gitops ? 1 : 0

  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  chart            = var.argocd_chart
  timeout          = 600

  values = [yamlencode({
    dex            = { enabled = false }
    notifications  = { enabled = false }
    applicationSet = { replicas = 0 }
    # Check Git every minute instead of every three.
    configs = { cm = { "timeout.reconciliation" = "60s" } }
  })]
}

resource "helm_release" "kyverno" {
  count = var.gitops ? 1 : 0

  name             = "kyverno"
  namespace        = "kyverno"
  create_namespace = true
  chart            = var.kyverno_chart
  timeout          = 600

  # Only the part that checks new pods is needed here.
  values = [yamlencode({
    backgroundController = { enabled = false }
    cleanupController    = { enabled = false }
    reportsController    = { enabled = false }
  })]
}
