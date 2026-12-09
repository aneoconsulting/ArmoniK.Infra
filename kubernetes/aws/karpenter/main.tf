locals {
  tags = merge(var.tags, { module = "karpenter" })
}

# Controller role, node role with its access entry, and the SQS queue that EventBridge feeds with the spot
# interruptions, rebalance recommendations and instance state changes
module "karpenter" {
  source  = "terraform-aws-modules/eks/aws//modules/karpenter"
  version = "21.29.0"

  cluster_name = var.cluster_name
  # Made below, so that the controller release can wait for it
  create_pod_identity_association = false

  # The controller policy exceeds the 6144 characters of a managed policy; an inline one takes 10240
  enable_inline_policy = true

  # Named, since the EC2NodeClass references it
  node_iam_role_use_name_prefix     = false
  node_iam_role_name                = "${var.cluster_name}-karpenter-node"
  node_iam_role_additional_policies = var.node_iam_role_additional_policies

  tags = local.tags
}

# Pod Identity injects the credentials at pod creation: the controller release reads its service account from this
# association, so it waits for it
resource "aws_eks_pod_identity_association" "karpenter" {
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = "karpenter"
  role_arn        = module.karpenter.iam_role_arn
  tags            = local.tags

  # Exception to the rule of never depending on a whole module, deliberate: the submodule writes the controller policy
  # in a resource none of its outputs references, so without this a destroy deletes it first, in parallel, while the
  # controller still has nodes to terminate (NodeClaim finalizers); the NodePools and the destroy then wait forever.
  # The whole submodule makes the association, then the release and the NodePools, wait for the policy at creation
  # and go before it at destruction. Only this resource waits on the submodule, so none of its data sources is deferred.
  depends_on = [module.karpenter]
}

resource "helm_release" "karpenter" {
  name       = "karpenter"
  namespace  = var.namespace
  repository = var.chart_repository
  chart      = "karpenter"
  version    = var.chart_version
  values     = concat([yamlencode(local.karpenter_values)], var.karpenter_values)
  wait       = true
  timeout    = var.timeout
}

# The EC2NodeClass and the NodePools, whose CRDs come with the karpenter release. Destroyed before the controller: the
# uninstall waits until every object is gone, so until Karpenter has terminated the nodes of the NodePools and lifted
# the finalizer of the EC2NodeClass. On a timeout Helm purges the release all the same, and a second destroy would
# remove the controller with nodes left: timeout must cover the termination of the nodes.
resource "helm_release" "node_pools" {
  name      = "karpenter-node-pools"
  namespace = var.namespace
  chart     = "${path.module}/charts/node-pools"
  values    = [yamlencode(local.node_pools_values)]
  wait      = true
  timeout   = var.timeout

  depends_on = [helm_release.karpenter]
}
