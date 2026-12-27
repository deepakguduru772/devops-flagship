variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "ap-south-1"
}

variable "project" {
  description = "Name used for resources and tags."
  type        = string
  default     = "devops-flagship"
}

variable "instance_type" {
  description = "EC2 instance size."
  type        = string
  default     = "t3.small" # 2 GB of memory: the API, Prometheus and Grafana need more than 1 GB.
}

# No default on purpose: the API and Grafana have no login, so choose who can reach it.
variable "allowed_cidr" {
  description = "IPv4 range allowed to reach the API and Grafana, for example 203.0.113.10/32."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.allowed_cidr))
    error_message = "allowed_cidr must be an IPv4 CIDR range, for example 203.0.113.10/32."
  }
}

# GitHub gives newer repositories sign-in names that include numeric IDs:
# OWNER@OWNER_ID/REPO@REPO_ID. A deleted and re-created name cannot reuse them.
variable "github_repository" {
  description = "Repository allowed to deploy, as it appears in GitHub's OIDC subject."
  type        = string
  default     = "deepakguduru772@215877687/devops-flagship@1514132785"

  validation {
    condition     = can(regex("^[^/@*]+@[0-9]+/[^/@*]+@[0-9]+$", var.github_repository))
    error_message = "github_repository must look like OWNER@OWNER_ID/REPO@REPO_ID."
  }
}
