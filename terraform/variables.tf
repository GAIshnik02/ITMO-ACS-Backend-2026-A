variable "cloud_id" {
  description = "Yandex Cloud ID"
  type        = string
}

variable "folder_id" {
  description = "Folder dedicated to the lab"
  type        = string
}

variable "admin_cidr" {
  description = "Your public IPv4 address with /32, used for SSH and the demo API"
  type        = string
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && endswith(var.admin_cidr, "/32")
    error_message = "Specify a single public IPv4 address in CIDR format (e.g. 203.0.113.5/32)."
  }
}

variable "ssh_public_key_path" {
  description = "Path to the public SSH key (not the private key)"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "name_prefix" {
  description = "Prefix for lab resources"
  type        = string
  default     = "acs-lab7"
}

variable "k3s_version" {
  description = "Pinned K3s release"
  type        = string
  default     = "v1.32.11+k3s1"
}

variable "node_cores" {
  type    = number
  default = 4
}

variable "node_memory_gb" {
  type    = number
  default = 8
}

variable "node_core_fraction" {
  description = "Guaranteed CPU percentage (100 for predictable startup; 50 is cheaper)"
  type        = number
  default     = 100
  validation {
    condition     = contains([20, 50, 100], var.node_core_fraction)
    error_message = "Use 20, 50 or 100."
  }
}

variable "node_disk_gb" {
  description = "SSD boot disk, including K3s local-path volumes"
  type        = number
  default     = 50
}

variable "deploy_cluster" {
  description = "Set false to keep only Container Registry, or to remove the running lab after the demo"
  type        = bool
  default     = true
}
