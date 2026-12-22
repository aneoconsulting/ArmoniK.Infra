# Simple example

Aurora PostgreSQL cluster with the default values: one db.r8g.large instance, standard storage, no proxy.

```bash
terraform init
terraform apply -var vpc_id=<vpc> -var 'subnet_ids=["<subnet-a>","<subnet-b>"]'
```
