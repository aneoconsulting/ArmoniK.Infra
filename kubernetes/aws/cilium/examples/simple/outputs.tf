output "agent_not_ready_taint" {
  description = "Taint to set on the nodes at their creation."
  value       = module.simple_cilium.agent_not_ready_taint
}
