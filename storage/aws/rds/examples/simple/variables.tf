variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-3"
}

variable "vpc_id" {
  description = "VPC of the instance."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets of the instance, in at least two availability zones."
  type        = list(string)
}

variable "client_cidr_blocks" {
  description = "IPv4 ranges allowed to connect to the instance."
  type        = list(string)
  default     = []
}
