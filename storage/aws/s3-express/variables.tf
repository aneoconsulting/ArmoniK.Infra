variable "name" {
  description = "Base name of the bucket, which is <name>--<availability_zone_id>--x-s3: lowercase letters, digits and hyphens."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]{0,40}[a-z0-9])?$", var.name)) && !strcontains(var.name, "--")
    error_message = "\"name\" must be up to 42 lowercase letters, digits or hyphens, start and end with a letter or a digit, and not hold two hyphens in a row."
  }
}

variable "availability_zone_id" {
  description = "Availability Zone ID (such as euw3-az1, not the zone name of the account) offering S3 Express One Zone: https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-express-Regions-and-Zones.html. The clients get the lowest latency from the same zone."
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key of SSE-KMS (with an S3 Bucket Key, as directory buckets require). Null keeps SSE-S3, which costs no KMS request per object."
  type        = string
  default     = null
}

variable "abort_incomplete_multipart_upload_days" {
  description = "Days after which S3 deletes the parts of an unfinished multipart upload, such as one a killed process left; billed storage until then. Null keeps them."
  type        = number
  default     = 1
}

variable "force_destroy" {
  description = "Delete the objects with the bucket on destroy: a directory bucket is only deleted empty."
  type        = bool
  default     = false
  nullable    = false
}
