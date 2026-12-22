# Simple example

RDS for PostgreSQL instance with the defaults of the module, in a single zone, without deletion protection nor final
snapshot.

```bash
terraform init
terraform apply -var vpc_id=<vpc> -var 'subnet_ids=["<subnet-a>","<subnet-b>"]' -var 'client_cidr_blocks=["<cidr>"]'
```
