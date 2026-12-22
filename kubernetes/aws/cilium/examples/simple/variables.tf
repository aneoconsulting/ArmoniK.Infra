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

variable "cluster_name" {
  description = "New EKS cluster, with the eks-pod-identity-agent add-on and neither the vpc-cni nor the kube-proxy add-on."
  type        = string
}

variable "node_group" {
  description = "Managed node group of the operator."
  type        = string
}
