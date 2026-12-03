output "node_pools" {
  description = "Scheduling of the pods on each node pool: node_selector, and tolerations for the tainted pools. Known once the node pools exist, so that what reads it waits for them."
  value = {
    for name, p in var.node_pools : name => {
      node_selector = { (var.pool_label) = name }
      tolerations = p.taint ? [{
        key      = var.pool_label
        operator = "Equal"
        value    = name
        effect   = "NoSchedule"
      }] : []
    }
  }
  depends_on = [kubectl_manifest.node_pools]
}

output "node_iam_role_name" {
  description = "Name of the role of the nodes Karpenter creates."
  value       = module.karpenter.node_iam_role_name
}

output "node_iam_role_arn" {
  description = "ARN of the role of the nodes Karpenter creates, to grant a pull from a registry of another account."
  value       = module.karpenter.node_iam_role_arn
}

output "controller_iam_role_arn" {
  description = "ARN of the role of the Karpenter controller."
  value       = module.karpenter.iam_role_arn
}

output "queue_name" {
  description = "SQS queue of the interruption events Karpenter drains its nodes on."
  value       = module.karpenter.queue_name
}
