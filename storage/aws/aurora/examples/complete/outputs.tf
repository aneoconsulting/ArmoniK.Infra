output "host" {
  description = "Writer endpoint of the cluster, for the GetEvents streams."
  value       = module.complete_aurora.host
}

output "pooler_host" {
  description = "Endpoint of the RDS Proxy, for every other Core connection."
  value       = module.complete_aurora.pooler_host
}

output "secret_name" {
  description = "Secrets Manager secret of the credentials."
  value       = module.complete_aurora.secret_name
}

output "ca_cert" {
  description = "PEM certificates of the cluster and proxy CAs."
  value       = module.complete_aurora.ca_cert
}
