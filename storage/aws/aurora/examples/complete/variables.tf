variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-3"
}

variable "vpc_id" {
  description = "VPC of the cluster."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets of the cluster and of the proxy, in at least two availability zones."
  type        = list(string)
}

variable "client_security_group_ids" {
  description = "Security groups allowed to connect to the cluster and to the proxy, such as the one of the EKS nodes."
  type        = list(string)
  default     = []
}

variable "availability_zones" {
  description = "Zones of the instances, among those of the subnets. Empty lets AWS choose."
  type        = list(string)
  default     = []
}
