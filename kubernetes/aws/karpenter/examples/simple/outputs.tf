output "node_pools" {
  description = "Node selector and tolerations of each node pool."
  value       = module.simple_karpenter.node_pools
}
