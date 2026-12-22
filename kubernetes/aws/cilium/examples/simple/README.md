# Simple example

Cilium in ENI mode, kube-proxy replaced, on an EKS cluster created without the VPC CNI and kube-proxy add-ons, its
operator on a managed node group.

```bash
terraform init
terraform apply -var cluster_name=<cluster> -var node_group=<node group>
```
