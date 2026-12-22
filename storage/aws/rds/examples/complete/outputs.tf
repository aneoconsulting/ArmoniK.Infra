output "host" {
  description = "Endpoint of the instance."
  value       = module.complete_rds.host
}

output "secret_name" {
  description = "Secrets Manager secret of the credentials."
  value       = module.complete_rds.secret_name
}
