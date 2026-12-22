# secret_string_wo keeps the token out of the state; bump dockerhub_token_version to send a new one. ECR requires the
# ecr-pullthroughcache/ prefix and the default encryption key.
resource "aws_secretsmanager_secret" "dockerhub" {
  name                    = "ecr-pullthroughcache/cache-complete-dockerhub"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "dockerhub" {
  secret_id = aws_secretsmanager_secret.dockerhub.id
  secret_string_wo = jsonencode({
    username    = var.dockerhub_username
    accessToken = var.dockerhub_token
  })
  secret_string_wo_version = var.dockerhub_token_version
}

module "complete_cache" {
  source = "../.."
  name   = "cache-complete"
  upstreams = {
    dockerhub = {
      registry = "registry-1.docker.io"
      # Read from the version, so that the rule waits for the credentials
      credential_arn = aws_secretsmanager_secret_version.dockerhub.arn
    }
    quay = { registry = "quay.io" }
  }
  keep_images = 5
  tags = {
    example = "complete"
  }
}
