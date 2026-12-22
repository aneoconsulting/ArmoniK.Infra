output "status" {
  description = "Status of the cilium release, known once the agents and the operator are ready: what needs the pod network can wait on it."
  value       = helm_release.cilium.status
}

output "agent_not_ready_taint" {
  description = "Taint the agent removes from its node once the pod network is ready: set it at the creation of the nodes (startup_taints of the karpenter module, taints of a node group), so that no pod starts there before."
  value = {
    key    = "node.cilium.io/agent-not-ready"
    value  = "true"
    effect = "NoExecute"
  }
}

output "operator_iam_role_arn" {
  description = "Role of the operator, bound to the cilium-operator service account by EKS Pod Identity."
  value       = aws_iam_role.operator.arn
}
