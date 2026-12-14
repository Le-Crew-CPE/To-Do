# Chaque membre du groupe règle SES valeurs dans terraform.tfvars
# (copie de terraform.tfvars.example, non versionnée). Seul « owner » est obligatoire.

variable "owner" {
  description = "Prénom du propriétaire, en minuscules. La VM s'appellera vm-<owner> : chacun gère la sienne sans toucher à celle des autres."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.owner))
    error_message = "owner : minuscules, chiffres ou tirets, 2 à 21 caractères, commençant par une lettre (ex. « martial »)."
  }
}

variable "incus_remote" {
  description = "Nom du serveur Incus dans la CLI (voir « incus remote list »)."
  type        = string
  default     = "phorge"
}

variable "incus_project" {
  description = "Projet Incus du groupe."
  type        = string
  default     = "groupe5"
}

variable "image" {
  description = "Image de la VM. Ubuntu 24.04 LTS, variante « cloud » (cloud-init et agent Incus inclus)."
  type        = string
  default     = "images:ubuntu/noble/cloud"
}

variable "cpu" {
  description = "Nombre de vCPU. Le quota du groupe est de 2 vCPU au total."
  type        = number
  default     = 1

  validation {
    condition     = var.cpu >= 1 && var.cpu <= 2 && floor(var.cpu) == var.cpu
    error_message = "cpu : entier entre 1 et 2 (quota du groupe : 2 vCPU au total)."
  }
}

variable "memory" {
  description = "Mémoire vive, en MiB ou GiB (ex. 1GiB, 1536MiB). Le quota du groupe est de 3 GiB au total."
  type        = string
  default     = "1GiB"

  validation {
    condition = try(
      (endswith(var.memory, "GiB") ? tonumber(trimsuffix(var.memory, "GiB")) * 1024 : tonumber(trimsuffix(var.memory, "MiB"))) <= 3072
      && can(regex("^[1-9][0-9]*(MiB|GiB)$", var.memory)),
      false
    )
    error_message = "memory : nombre suivi de MiB ou GiB, au plus 3GiB (quota du groupe)."
  }
}

variable "disk_size" {
  description = "Taille du disque système. 10GiB suffisent ; le profil par défaut en prendrait 30 sur les 65 du groupe."
  type        = string
  default     = "10GiB"

  validation {
    condition     = can(regex("^[1-9][0-9]*GiB$", var.disk_size))
    error_message = "disk_size : nombre suivi de GiB (ex. 10GiB)."
  }
}

variable "storage_pool" {
  description = "Pool de stockage du disque système (Ceph partagé par le cluster)."
  type        = string
  default     = "remote"
}

variable "timezone" {
  description = "Fuseau horaire de la VM."
  type        = string
  default     = "Europe/Paris"
}
