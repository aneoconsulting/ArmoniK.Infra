module "simple_karpenter" {
  source       = "../.."
  cluster_name = var.cluster_name
  controller_node_selector = {
    "eks.amazonaws.com/nodegroup" = var.node_group
  }
  node_pools = {
    # Everything that tolerates no taint
    default = {}
    # Batch workloads, spot first
    workers = {
      capacity_types       = ["spot", "on-demand"]
      instance_categories  = ["c", "m"]
      taint                = true
      limits               = { cpu = "200" }
      consolidation_policy = "WhenEmpty"
      consolidate_after    = "1m"
    }
  }
}
