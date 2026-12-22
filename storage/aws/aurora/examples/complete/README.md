# Complete example

Aurora PostgreSQL cluster with two db.r8g.xlarge instances, I/O-Optimized storage, a KMS key of its own and an RDS
Proxy in front of the writer.

```bash
terraform init
terraform apply -var vpc_id=<vpc> -var 'subnet_ids=["<subnet-a>","<subnet-b>"]' -var 'client_security_group_ids=["<sg>"]'
```
