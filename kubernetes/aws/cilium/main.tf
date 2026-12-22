locals {
  tags = merge(var.tags, { module = "cilium" })

  # Default tolerations of the operator in the chart, kept when var.tolerations replaces the list; the chart adds
  # node.cilium.io/agent-not-ready itself
  operator_tolerations = [
    { key = "node-role.kubernetes.io/control-plane", operator = "Exists" },
    { key = "node-role.kubernetes.io/master", operator = "Exists" },
    { key = "node.kubernetes.io/not-ready", operator = "Exists" },
    { key = "node.cloudprovider.kubernetes.io/uninitialized", operator = "Exists" },
  ]
}

# The operator manages the ENIs of the nodes and their secondary IPs, which the agents give to the pods
# (https://docs.cilium.io/en/stable/network/concepts/ipam/eni/#required-privileges, the list of the chart version).
data "aws_iam_policy_document" "operator" {
  statement {
    actions = [
      "ec2:DescribeNetworkInterfaces",
      "ec2:DescribeSubnets",
      "ec2:DescribeVpcs",
      "ec2:DescribeRouteTables",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeInstances",
      "ec2:DescribeInstanceTypes",
      "ec2:DescribeTags",
      "ec2:CreateNetworkInterface",
      "ec2:AttachNetworkInterface",
      "ec2:DetachNetworkInterface",
      "ec2:DeleteNetworkInterface",
      "ec2:ModifyNetworkInterfaceAttribute",
      "ec2:AssignPrivateIpAddresses",
      "ec2:UnassignPrivateIpAddresses",
      "ec2:CreateTags",
    ]
    resources = ["*"]
  }
}

data "aws_iam_policy_document" "operator_trust" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-name"
      values   = [var.cluster_name]
    }
  }
}

resource "aws_iam_role" "operator" {
  name_prefix        = "${substr(var.cluster_name, 0, 20)}-cilium-operator-"
  description        = "Cilium operator of the EKS cluster ${var.cluster_name}: ENIs and secondary IPs of the nodes"
  assume_role_policy = data.aws_iam_policy_document.operator_trust.json
  tags               = local.tags
}

resource "aws_iam_role_policy" "operator" {
  name   = "eni"
  role   = aws_iam_role.operator.id
  policy = data.aws_iam_policy_document.operator.json
}

# Before the release: EKS injects the credentials when the pod is created
resource "aws_eks_pod_identity_association" "operator" {
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = "cilium-operator"
  role_arn        = aws_iam_role.operator.arn
  tags            = local.tags

  depends_on = [aws_iam_role_policy.operator]
}

resource "helm_release" "cilium" {
  name       = "cilium"
  namespace  = aws_eks_pod_identity_association.operator.namespace
  repository = var.chart_repository
  chart      = "cilium"
  version    = var.chart_version
  values = concat([yamlencode({
    image = { repository = "${var.image_registry}/cilium/cilium" }

    # ENI mode: the pods take secondary IPs of ENIs on their node, so they are VPC IPs, reachable from the VPC (the
    # EKS control plane calling the webhooks, a load balancer targeting the pods) and routed without overlay. The
    # ENIs take the security groups of the primary ENI of the node.
    ipam = { mode = "eni" }
    # The operator tags the ENIs it creates with this name and garbage collects the dangling ones carrying it; with
    # the chart default, it would collect those of every other cluster of the account left on the default too
    cluster               = { name = var.cluster_name }
    eni                   = { enabled = true, awsReleaseExcessIPs = true }
    routingMode           = "native"
    ipv4NativeRoutingCIDR = var.native_routing_cidr
    enableIPv4Masquerade  = var.masquerade

    kubeProxyReplacement = var.kube_proxy_replacement
    k8sServiceHost       = trimprefix(var.cluster_endpoint, "https://")
    k8sServicePort       = 443

    # The agents expose their metrics; the ServiceMonitors come with the caller's Prometheus, whose CRDs usually
    # do not exist yet when the network of the cluster is installed
    prometheus = { enabled = true }
    hubble = {
      enabled = true
      metrics = { enabled = length(var.hubble.metrics) == 0 ? null : var.hubble.metrics }
      relay = {
        enabled      = var.hubble.relay
        image        = { repository = "${var.image_registry}/cilium/hubble-relay" }
        nodeSelector = var.node_selector
        tolerations  = [for t in var.tolerations : { for k, v in t : k => v if v != null }]
      }
      ui = {
        enabled      = var.hubble.ui
        nodeSelector = var.node_selector
        tolerations  = [for t in var.tolerations : { for k, v in t : k => v if v != null }]
        backend      = { image = { repository = "${var.image_registry}/cilium/hubble-ui-backend" } }
        frontend     = { image = { repository = "${var.image_registry}/cilium/hubble-ui" } }
      }
    }

    operator = {
      # The -aws variant, which the chart picks in ENI mode
      image        = { repository = "${var.image_registry}/cilium/operator" }
      nodeSelector = var.node_selector
      # The chart's own, which the list replaces: the operator must run on nodes whose agent is not ready yet
      tolerations = concat(local.operator_tolerations, [for t in var.tolerations : { for k, v in t : k => v if v != null }])
      prometheus  = { enabled = true }
    }
    envoy   = { image = { repository = "${var.image_registry}/cilium/cilium-envoy" } }
    certgen = { image = { repository = "${var.image_registry}/cilium/certgen" } }
  })], var.values)

  wait    = true
  timeout = var.timeout

  lifecycle {
    precondition {
      condition     = can(regex("^([a-z0-9][-a-z0-9]{0,30})?[a-z0-9]$", var.cluster_name))
      error_message = "Cilium names its cluster after cluster_name, which must then have at most 32 lower case alphanumeric characters and '-', starting and ending with an alphanumeric character."
    }
  }
}
