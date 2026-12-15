# Simple example

Karpenter on an existing EKS cluster, its controller on a managed node group, with a `default` node pool and a
tainted `workers` pool of spot instances.

```bash
terraform init
terraform apply -var cluster_name=<cluster> -var node_group=<node group>
```
