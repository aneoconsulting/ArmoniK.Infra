# Complete example

RDS for PostgreSQL db.m8g.xlarge instance with a standby in another zone, a pinned minor version, storage growing up to
500 GiB and a KMS key of its own.

```bash
terraform init
terraform apply -var vpc_id=<vpc> -var 'subnet_ids=["<subnet-a>","<subnet-b>"]' -var 'client_security_group_ids=["<sg>"]'
```
