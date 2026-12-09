locals {
  discovery_tag = coalesce(var.discovery_tag, var.cluster_name)

  # Values of the karpenter chart, before the documents of karpenter_values
  karpenter_values = {
    settings = {
      clusterName       = var.cluster_name
      interruptionQueue = module.karpenter.queue_name
    }
    serviceAccount = { name = aws_eks_pod_identity_association.karpenter.service_account }
    controller = {
      image = { repository = "${var.registries.ecr_public}/karpenter/controller" }
    }
    nodeSelector = merge({ "kubernetes.io/os" = "linux" }, var.controller_node_selector)
  }

  node_class = {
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
  }

  node_pools = [
    for name, pool in var.node_pools : {
      apiVersion = "karpenter.sh/v1"
      kind       = "NodePool"
      metadata   = { name = name }
      spec = {
        template = {
          metadata = { labels = { (var.pool_label) = name } }
          spec = {
            nodeClassRef = {
              group = "karpenter.k8s.aws"
              kind  = "EC2NodeClass"
              name  = local.node_class.metadata.name
            }
            taints = pool.taint ? [{
              key    = var.pool_label
              value  = name
              effect = "NoSchedule"
            }] : []
            startupTaints = [for t in var.startup_taints : { for k, v in t : k => v if v != null }]
            # Gt only: the minimums are exclusive bounds
            requirements = concat([
              { key = "karpenter.sh/capacity-type", operator = "In", values = pool.capacity_types },
              { key = "kubernetes.io/arch", operator = "In", values = pool.architectures },
              { key = "karpenter.k8s.aws/instance-category", operator = "In", values = pool.instance_categories },
              { key = "karpenter.k8s.aws/instance-generation", operator = "Gt", values = [tostring(pool.min_generation - 1)] },
              { key = "karpenter.k8s.aws/instance-cpu", operator = "Gt", values = [tostring(pool.min_cpu - 1)] },
              ], pool.zones == null ? [] : [
              { key = "topology.kubernetes.io/zone", operator = "In", values = pool.zones },
            ])
          }
        }
        limits = pool.limits
        disruption = {
          consolidationPolicy = pool.consolidation_policy
          consolidateAfter    = pool.consolidate_after
        }
      }
    }
  ]

  # Values of the local node-pools chart, which applies each manifest as it is
  node_pools_values = { manifests = concat([local.node_class], local.node_pools) }
}
