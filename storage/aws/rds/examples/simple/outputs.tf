output "host" {
  description = "Endpoint of the instance."
  value       = module.simple_rds.host
}

output "secret_name" {
  description = "Secrets Manager secret of the credentials."
  value       = module.simple_rds.secret_name
}
