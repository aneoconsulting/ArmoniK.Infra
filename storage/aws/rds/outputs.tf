output "identifier" {
  description = "Identifier of the instance, the dimension of its CloudWatch metrics."
  value       = aws_db_instance.rds.identifier
}

output "arn" {
  description = "ARN of the instance."
  value       = aws_db_instance.rds.arn
}

output "resource_id" {
  description = "Resource ID of the instance, the one of IAM database authentication."
  value       = aws_db_instance.rds.resource_id
}

output "host" {
  description = "Endpoint of the instance, the same after a failover of multi_az."
  value       = aws_db_instance.rds.address
}

output "port" {
  description = "PostgreSQL port of the instance."
  value       = aws_db_instance.rds.port
}

output "database" {
  description = "Name of the database."
  value       = aws_db_instance.rds.db_name
}

output "username" {
  description = "PostgreSQL user of Core, the master user."
  value       = aws_db_instance.rds.username
}

output "password" {
  description = "Password of the PostgreSQL user."
  value       = random_password.master.result
  sensitive   = true
}

output "secret_arn" {
  description = "ARN of the Secrets Manager secret of the credentials, JSON with the keys username and password."
  value       = aws_secretsmanager_secret.credentials.arn
  depends_on  = [aws_secretsmanager_secret_version.credentials]
}

output "secret_name" {
  description = "Name of the Secrets Manager secret of the credentials, the key an External Secrets store reads."
  value       = aws_secretsmanager_secret.credentials.name
  depends_on  = [aws_secretsmanager_secret_version.credentials]
}

output "ca_cert" {
  description = "PEM certificates to verify the server certificate against: the RDS CA bundle of the region."
  value       = data.http.rds_ca.response_body
}

output "security_group_id" {
  description = "Security group of the instance."
  value       = aws_security_group.rds.id
}
