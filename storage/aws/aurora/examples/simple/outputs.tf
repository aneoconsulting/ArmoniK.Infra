output "host" {
  description = "Writer endpoint of the cluster."
  value       = module.simple_aurora.host
}

output "secret_name" {
  description = "Secrets Manager secret of the credentials."
  value       = module.simple_aurora.secret_name
}
