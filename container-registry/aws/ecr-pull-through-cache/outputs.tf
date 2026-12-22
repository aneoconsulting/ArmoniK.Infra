output "urls" {
  description = "Image prefix of each pull-through cache, keyed like var.upstreams: <account>.dkr.ecr.<region>.amazonaws.com/<name>/<key>. The upstream path of an image follows it."
  value       = { for key, rule in aws_ecr_pull_through_cache_rule.this : key => "${local.registry}/${rule.ecr_repository_prefix}" }
  # The first pull creates a repository from the template
  depends_on = [aws_ecr_repository_creation_template.this]
}

output "registry" {
  description = "Host of the caches, <account>.dkr.ecr.<region>.amazonaws.com, for a registry login."
  value       = local.registry
}

output "pull_policy_arn" {
  description = "IAM policy to attach to what pulls through the caches, such as the role of the EKS nodes: it also allows the creation of the repository on the first pull."
  value       = aws_iam_policy.pull.arn
}
