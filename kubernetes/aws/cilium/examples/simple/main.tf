data "aws_vpc" "this" {
  id = data.aws_eks_cluster.this.vpc_config[0].vpc_id
}

module "simple_cilium" {
  source              = "../.."
  cluster_name        = var.cluster_name
  cluster_endpoint    = data.aws_eks_cluster.this.endpoint
  native_routing_cidr = data.aws_vpc.this.cidr_block
  node_selector = {
    "eks.amazonaws.com/nodegroup" = var.node_group
  }
}
