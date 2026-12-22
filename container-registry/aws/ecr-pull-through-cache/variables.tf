variable "name" {
  description = "Prefix of the cached repositories, <name>/<key of upstreams>/<upstream path>: lowercase letters, digits or hyphens, starting with a letter. ECR accepts at most 30 characters for <name>/<key>."
  type        = string
  validation {
    condition     = can(regex("^[a-z]([-a-z0-9]{0,26}[a-z0-9])?$", var.name))
    error_message = "\"name\" must be up to 28 lowercase letters, digits or hyphens, start with a letter and not end with a hyphen."
  }
}

variable "upstreams" {
  description = <<-EOT
    Pull-through caches, one rule per upstream registry, keyed by a short name that ends the repository prefix. An
    image keeps its upstream path behind the url of its cache: quay.io/jetstack/cert-manager-controller is
    <urls.quay>/jetstack/cert-manager-controller, and the official Docker Hub images take the library/ prefix.
    * registry: host of the upstream, one ECR supports: quay.io, registry.k8s.io and public.ecr.aws without
      credentials; registry-1.docker.io (Docker Hub), ghcr.io, registry.gitlab.com, <name>.azurecr.io and cgr.dev with
      them. See https://docs.aws.amazon.com/AmazonECR/latest/userguide/pull-through-cache.html.
    * credential_arn: Secrets Manager secret of the upstream credentials, a JSON object with the username and
      accessToken keys. ECR wants it in the account and region of the caches, named ecr-pullthroughcache/<any>, and
      encrypted with the default aws/secretsmanager key.
  EOT
  type = map(object({
    registry       = string
    credential_arn = optional(string)
  }))
  default = {
    quay       = { registry = "quay.io" }
    k8s        = { registry = "registry.k8s.io" }
    ecr-public = { registry = "public.ecr.aws" }
  }
  nullable = false
  validation {
    condition     = alltrue([for key in keys(var.upstreams) : can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", key))])
    error_message = "The keys of \"upstreams\" must be lowercase letters or digits, in words separated by single hyphens."
  }
  validation {
    condition = alltrue([for upstream in values(var.upstreams) :
      contains(["quay.io", "registry.k8s.io", "public.ecr.aws"], upstream.registry) || upstream.credential_arn != null
    ])
    error_message = "ECR caches only quay.io, registry.k8s.io and public.ecr.aws anonymously: the other upstreams need \"credential_arn\"."
  }
}

variable "keep_images" {
  description = "Images kept in each cached repository, the most recent ones; the next pull of a deleted one fetches it again. Null keeps them all."
  type        = number
  default     = 10
  validation {
    condition     = var.keep_images == null || try(var.keep_images >= 1 && floor(var.keep_images) == var.keep_images, false)
    error_message = "\"keep_images\" must be an integer of at least 1, or null."
  }
}

variable "tags" {
  description = "Tags of the pull policy. The cache rules take none, and tagging the repositories they create would need a role for ECR."
  type        = map(string)
  default     = {}
  nullable    = false
}
