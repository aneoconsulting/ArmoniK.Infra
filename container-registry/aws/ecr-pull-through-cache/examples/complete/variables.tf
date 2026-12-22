variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-west-3"
}

variable "dockerhub_username" {
  description = "Docker Hub user."
  type        = string
}

variable "dockerhub_token" {
  description = "Docker Hub access token."
  type        = string
  sensitive   = true
}

variable "dockerhub_token_version" {
  description = "Bump it to send a new token."
  type        = number
  default     = 1
}
