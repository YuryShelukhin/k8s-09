variable "yc_token" {
  description = "Yandex Cloud OAuth token"
  type        = string
  sensitive   = true
}

variable "cloud_id" {
  description = "Yandex Cloud ID"
  type        = string
}

variable "folder_id" {
  description = "Yandex Cloud Folder ID"
  type        = string
}

variable "zone" {
  description = "Yandex Cloud availability zone"
  type        = string
  default     = "ru-central1-a"
}

variable "ssh_public_key_path" {
  description = "Path to SSH public key"
  type        = string
  default     = "../secrets/ssh-key.pub"
}

variable "ssh_private_key_path" {
  description = "Path to SSH private key"
  type        = string
  default     = "../secrets/ssh-key"
}

variable "instances" {
  description = "Instance configuration"
  type = object({
    master = object({
      cores  = number
      memory = number
    })
    workers = object({
      count       = number
      name_prefix = string
      cores       = number
      memory      = number
    })
  })
  default = {
    master = {
      cores  = 2
      memory = 4
    }
    workers = {
      count       = 4
      name_prefix = "k8s-worker"
      cores       = 2
      memory      = 4
    }
  }
}