# Complete example

Docker Hub authenticated with a token stored in Secrets Manager (write-only, never in the state), Quay, and 5 images
kept per repository. Write-only attributes need Terraform 1.11 or later.

```bash
terraform init
terraform apply -var dockerhub_username=<user> -var dockerhub_token=<token>
```
