output "cluster_identifier" {
  description = "Identifier of the Aurora cluster."
  value       = aws_rds_cluster.aurora.id
}

output "cluster_arn" {
  description = "ARN of the Aurora cluster."
  value       = aws_rds_cluster.aurora.arn
}

output "cluster_resource_id" {
  description = "Resource ID of the cluster, the dimension of its CloudWatch metrics and of IAM database authentication."
  value       = aws_rds_cluster.aurora.cluster_resource_id
}

output "host" {
  description = "Writer endpoint of the cluster: the GetEvents logical replication streams of Core, and every Core process without a proxy."
  value       = aws_rds_cluster.aurora.endpoint
  # Usable once the writer exists
  depends_on = [aws_rds_cluster_instance.aurora]
}

output "reader_host" {
  description = "Reader endpoint of the cluster, load balanced over the readers (the writer without any)."
  value       = aws_rds_cluster.aurora.reader_endpoint
  depends_on  = [aws_rds_cluster_instance.aurora]
}

output "port" {
  description = "PostgreSQL port of the cluster."
  value       = aws_rds_cluster.aurora.port
}

output "pooler_host" {
  description = "Endpoint of the RDS Proxy, for every Core process but the GetEvents streams (the proxy does not relay logical replication). Null without the proxy."
  value       = try(aws_db_proxy.aurora[0].endpoint, null)
  depends_on  = [aws_db_proxy_target.aurora]
}

output "pooler_port" {
  description = "Port of the RDS Proxy, null without it."
  value       = var.proxy.enabled ? 5432 : null
}

output "database" {
  description = "Name of the database."
  value       = aws_rds_cluster.aurora.database_name
}

output "username" {
  description = "PostgreSQL user of Core, the master user."
  value       = aws_rds_cluster.aurora.master_username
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
  description = "PEM certificates to verify the server certificates against: the RDS CA bundle of the region, plus the Amazon Root CAs that issue the certificate of the proxy."
  value = join("\n", concat(
    [data.http.rds_ca.response_body],
    [for key in sort(keys(data.http.amazon_root_ca)) : data.http.amazon_root_ca[key].response_body],
  ))
}

output "security_group_id" {
  description = "Security group of the cluster and of the proxy."
  value       = aws_security_group.aurora.id
}
