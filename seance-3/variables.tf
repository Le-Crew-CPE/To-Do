variable "incus_remote_name" {
  description = "Nom du remote Incus (doit correspondre à celui de `incus remote add`)"
  type        = string
  default     = "incus-srv"
}

variable "incus_address" {
  description = "URL de l'API du serveur Incus"
  type        = string
}

variable "vm_image" {
  description = "Image source de la VM"
  type        = string
  default     = "images:debian/13/cloud"
}

variable "cpu" {
  description = "Nombre de vCPU"
  type        = number
  default     = 2
}

variable "memory" {
  description = "Mémoire allouée (ex : 1GiB)"
  type        = string
  default     = "20GiB"
}

variable "image" {
  description = "Image Ubuntu de la VM. Par défaut, Ubuntu 24.04 LTS (noble), variante « cloud » (cloud-init et agent Incus inclus)."
  type        = string
  default     = "images:ubuntu/noble/cloud"

  validation {
    condition     = can(regex("^images:ubuntu/[a-z]+(/cloud)?$", var.image))
    error_message = "image : une image Ubuntu du serveur « images: », ex. images:ubuntu/noble/cloud."
  }
}

variable "project" {
  description = "Projet Incus du groupe."
  type        = string
  default     = "groupe5"
}

variable "storage_pool" {
  description = "Pool de stockage du disque système (stockage partagé du cluster)."
  type        = string
  default     = "remote"
}

variable "disk_gib" {
  description = "Taille du disque système en GiB. 10 suffisent ; le profil par défaut en prendrait 30 sur les 65 du groupe."
  type        = number
  default     = 10

  validation {
    condition     = var.disk_gib >= 5 && var.disk_gib <= 30 && floor(var.disk_gib) == var.disk_gib
    error_message = "disk_gib : entier entre 5 et 30."
  }
}
