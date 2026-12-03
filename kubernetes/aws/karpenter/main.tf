locals {
  tags          = merge(var.tags, { module = "karpenter" })
  discovery_tag = coalesce(var.discovery_tag, var.cluster_name)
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
  values = concat([yamlencode({
    settings = {
      clusterName       = var.cluster_name
      interruptionQueue = module.karpenter.queue_name
    }
    serviceAccount = { name = aws_eks_pod_identity_association.karpenter.service_account }
    controller = {
      image = { repository = "${var.image_registry}/karpenter/controller" }
    }
    nodeSelector = merge({ "kubernetes.io/os" = "linux" }, var.controller_node_selector)
  })], var.controller_values)
  wait = true
}

# The EC2NodeClass and the NodePools, whose CRDs come with the karpenter release: kubectl_manifest, as
# kubernetes_manifest reads the CRD at plan time, before the release exists.
# wait: a destroy waits for the deletion to end. Karpenter terminates the nodes of a deleted NodePool, and the
# EC2NodeClass keeps its finalizer until they are gone; the controller release, and its policy, go only afterwards.
resource "kubectl_manifest" "node_class" {
  yaml_body = yamlencode({
    apiVersion = "karpenter.k8s.aws/v1"
    kind       = "EC2NodeClass"
    metadata   = { name = "default" }
    spec = merge({
      role             = module.karpenter.node_iam_role_name
      amiSelectorTerms = [{ alias = var.node_class.ami_alias }]
      subnetSelectorTerms = [{
        tags = { "karpenter.sh/discovery" = local.discovery_tag }
      }]
      # The security groups tagged as the subnets when security_group_ids is empty
      securityGroupSelectorTerms = concat(
        [for id in var.security_group_ids : { id = id }],
        length(var.security_group_ids) > 0 ? [] : [{ tags = { "karpenter.sh/discovery" = local.discovery_tag } }],
      )
      # Hop limit 1: pods get their AWS credentials from Pod Identity, never from the IMDS of the node
      metadataOptions = {
        httpEndpoint            = "enabled"
        httpTokens              = "required"
        httpPutResponseHopLimit = 1
      }
      blockDeviceMappings = [{
        deviceName = "/dev/xvda"
        ebs = {
          volumeSize          = var.node_class.volume_size
          volumeType          = "gp3"
          encrypted           = true
          deleteOnTermination = true
        }
      }]
    }, { for k, v in { userData = var.node_class.user_data } : k => v if v != "" })
  })
  wait = true

  depends_on = [helm_release.karpenter]
}

resource "kubectl_manifest" "node_pools" {
  for_each = var.node_pools
  yaml_body = yamlencode({
    apiVersion = "karpenter.sh/v1"
    kind       = "NodePool"
    metadata   = { name = each.key }
    spec = {
      template = {
        metadata = { labels = { (var.pool_label) = each.key } }
        spec = {
          nodeClassRef = {
            group = "karpenter.k8s.aws"
            kind  = "EC2NodeClass"
            name  = kubectl_manifest.node_class.name
          }
          taints = each.value.taint ? [{
            key    = var.pool_label
            value  = each.key
            effect = "NoSchedule"
          }] : []
          startupTaints = [for t in var.startup_taints : { for k, v in t : k => v if v != null }]
          # Gt only: the minimums are exclusive bounds
          requirements = concat([
            { key = "karpenter.sh/capacity-type", operator = "In", values = each.value.capacity_types },
            { key = "kubernetes.io/arch", operator = "In", values = each.value.architectures },
            { key = "karpenter.k8s.aws/instance-category", operator = "In", values = each.value.instance_categories },
            { key = "karpenter.k8s.aws/instance-generation", operator = "Gt", values = [tostring(each.value.min_generation - 1)] },
            { key = "karpenter.k8s.aws/instance-cpu", operator = "Gt", values = [tostring(each.value.min_cpu - 1)] },
            ], each.value.zones == null ? [] : [
            { key = "topology.kubernetes.io/zone", operator = "In", values = each.value.zones },
          ])
        }
      }
      limits = each.value.limits
      disruption = {
        consolidationPolicy = each.value.consolidation_policy
        consolidateAfter    = each.value.consolidate_after
      }
    }
  })
  wait = true
}
