data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  region     = data.aws_region.current.region
  registry   = "${local.account_id}.dkr.ecr.${local.region}.${data.aws_partition.current.dns_suffix}"
  tags       = merge(var.tags, { module = "ecr-pull-through-cache" })
}

resource "aws_ecr_pull_through_cache_rule" "this" {
  for_each              = var.upstreams
  ecr_repository_prefix = "${var.name}/${each.key}"
  upstream_registry_url = each.value.registry
  credential_arn        = each.value.credential_arn

  lifecycle {
    precondition {
      condition     = length("${var.name}/${each.key}") <= 30
      error_message = "ECR limits the prefix of a cache to 30 characters: ${var.name}/${each.key} is longer."
    }
  }
}

# Settings of the repositories ECR creates on the first pull of each image. No resource_tags nor KMS key: ECR would need
# a custom_role_arn for them, and the creation of every repository would fail without it.
resource "aws_ecr_repository_creation_template" "this" {
  prefix               = var.name
  description          = "Pull-through caches ${var.name}"
  applied_for          = ["PULL_THROUGH_CACHE"]
  image_tag_mutability = "MUTABLE"

  encryption_configuration {
    encryption_type = "AES256"
  }

  lifecycle_policy = var.keep_images == null ? null : jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the ${var.keep_images} most recent images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = var.keep_images
      }
      action = { type = "expire" }
    }]
  })
}

# A pull through the cache creates the repository and imports the image on behalf of the caller
data "aws_iam_policy_document" "pull" {
  statement {
    sid = "PullThroughCache"
    actions = [
      "ecr:BatchImportUpstreamImage",
      "ecr:CreateRepository",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchCheckLayerAvailability",
    ]
    resources = ["arn:${local.partition}:ecr:${local.region}:${local.account_id}:repository/${var.name}/*"]
  }

  statement {
    sid       = "Authorization"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "pull" {
  name_prefix = "${var.name}-ecr-pull-through-"
  description = "Pull images through the ECR caches ${var.name}"
  policy      = data.aws_iam_policy_document.pull.json
  tags        = local.tags
}
