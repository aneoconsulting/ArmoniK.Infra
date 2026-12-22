# Simple example

The default upstreams (Quay, registry.k8s.io, public ECR), without credentials.

```bash
terraform init
terraform apply
docker pull $(terraform output -json urls | jq -r .quay)/prometheus/node-exporter:v1.12.1
terraform destroy
```

The pull needs a `docker login` on the registry with `aws ecr get-login-password`. The repository it creates stays after
the destroy, see the README of the module.
