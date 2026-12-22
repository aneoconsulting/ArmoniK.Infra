# AWS Cilium

[Cilium](https://cilium.io) as the CNI of an EKS cluster, in place of the VPC CNI, in ENI mode: the pods take
secondary IPs of ENIs that the Cilium operator attaches to their node, so they keep VPC IPs, reachable from the VPC
(the EKS control plane calling the webhooks, a load balancer targeting the pods in IP mode) and routed without overlay.

This module creates:

* The role of the operator, with the EC2 permissions of the ENI mode, bound to `<namespace>/cilium-operator` by EKS
  Pod Identity.
* The cilium release: the agents (DaemonSet), the operator, Envoy, and Hubble with its relay and flow metrics. By
  default the agents also replace kube-proxy (`kube_proxy_replacement`) and reach the API through `cluster_endpoint`.

The cluster needs the `eks-pod-identity-agent` add-on (`pod_identity` of the eks module), and neither the VPC CNI nor,
with `kube_proxy_replacement`, kube-proxy: `vpc_cni_enabled = false` and `kube_proxy_enabled = false` on the eks
module. Only for a new cluster: replacing the CNI of a running one leaves its pods without network until their node
is replaced.

The nodes join the cluster NotReady, until the agent starts on them. So the release must not wait for the nodes: read
`cluster_endpoint` from the cluster itself, not from something that waits for the node groups, and the release
installs alongside them. Taint the nodes with the `agent_not_ready_taint` output at their creation (`startup_taints` of
the karpenter module, `taints` of a node group): the agent removes it once the pod network of the node is ready.

The operator runs on the nodes of `node_selector` with `tolerations` for their taints, before any agent: the agents wait
for the IPs it gives the nodes. It tags the ENIs with `cluster_name`, the Cilium cluster name, and deletes the dangling
ones carrying it. The ENIs take the security groups of the primary ENI of the node, so the rules on the node security
group apply to the pods. On the EKS AL2023 AMI, the OS only manages the primary ENI and leaves the others to Cilium, as
it requires.

Any webhook on the Services with `failurePolicy: Fail`, such as the service mutator of the AWS Load Balancer Controller,
makes the release fail while its pods do not run yet: the Services of the release are rejected. Install it after the
`status` output, known once the agents and the operator are ready.

The release declares no ServiceMonitor: the agents (9962), the operator (9963) and Hubble (9965) expose metrics for a
Prometheus installed afterwards.

<!-- BEGIN_TF_DOCS -->
<!-- END_TF_DOCS -->

## Examples

```{toctree}
:maxdepth: 2
:glob:

examples/**
```
