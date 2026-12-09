# AWS Karpenter

[Karpenter](https://karpenter.sh) on an EKS cluster: it starts EC2 nodes for the pending pods, picking the instance
types, and removes them once empty or underused.

This module creates:

* The AWS side, through the karpenter submodule of terraform-aws-modules/eks: the role of the controller, bound to
  `<namespace>/karpenter` by EKS Pod Identity once its policy exists, so that the controller keeps its permissions
  until it is uninstalled, the role of the nodes with its EKS access entry, and the SQS queue that
  EventBridge feeds with the spot interruptions, rebalance recommendations and instance state changes, so that
  Karpenter drains a node before AWS takes it back.
* The controller (karpenter chart), on the nodes of `controller_node_selector`, which must be a managed node group:
  Karpenter cannot run on a node it manages.
* One EC2NodeClass (AL2023 AMI, subnets and security groups found by their `karpenter.sh/discovery` tag, root volume,
  user data) and one NodePool per entry of `node_pools`, labelled `<pool_label>=<name>` and optionally tainted the same
  way (`node_pools` output: the node selector and tolerations of each pool). Terraform builds them in `values.tf`, and
  the local chart `charts/node-pools` applies them in a release of their own, whose destroy waits until Karpenter has
  terminated their nodes, before the controller goes (`timeout`).

The cluster needs the `eks-pod-identity-agent` add-on (`pod_identity` of the eks module), and the subnets the
`karpenter.sh/discovery` tag (`use_karpenter` of the vpc module); the security groups are `security_group_ids`, such
as `node_security_group_id` of the eks module, or found by the same tag. With Cilium as the CNI, set `startup_taints` to
`node.cilium.io/agent-not-ready=true:NoExecute`, so that no pod starts on a node before its network. Set
`cluster_autoscaler_enabled` and `instance_refresh_enabled` of the eks module to false: both would act on the same
pods and interruptions.

<!-- BEGIN_TF_DOCS -->
<!-- END_TF_DOCS -->

## Examples

```{toctree}
:maxdepth: 2
:glob:

examples/**
```
