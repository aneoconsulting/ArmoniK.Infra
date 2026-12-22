variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-3"
}

variable "profile" {
  description = "AWS CLI profile, null for the credentials of the environment."
  type        = string
  default     = null
}

variable "availability_zone_id" {
  description = "Availability Zone ID offering S3 Express One Zone in the region."
  type        = string
  default     = "euw3-az1"
}
