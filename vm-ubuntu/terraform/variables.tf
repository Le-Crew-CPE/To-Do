# Chaque membre du groupe règle SES valeurs dans terraform.tfvars
# (copie de terraform.tfvars.example, non versionnée). Seul « owner » est obligatoire.
# Une valeur interdite est refusée ici, AVANT tout appel au serveur.

variable "owner" {
  description = "Prénom du propriétaire, en minuscules sans accent. La VM s'appellera vm-<owner> : chacun gère la sienne sans toucher à celle des autres."
  type        = string

  validation {
    # Nom d'hôte valide pour Incus : commence par une lettre, ne finit pas par un tiret.
    condition     = can(regex("^[a-z]([a-z0-9-]{0,19}[a-z0-9])$", var.owner)) && var.owner != "prenom"
    error_message = "owner : son prénom (pas « prenom »), en minuscules sans accent, chiffres ou tirets, 2 à 21 caractères, commençant par une lettre et ne finissant pas par un tiret (ex. « elodie », « thomas-b »)."
  }
}

variable "cpu" {
  description = "Nombre de vCPU. Quota du groupe : 2 vCPU au total, toutes VM confondues."
  type        = number
  default     = 1

  validation {
    condition     = var.cpu >= 1 && var.cpu <= 2 && floor(var.cpu) == var.cpu
    error_message = "cpu : entier entre 1 et 2 (quota du groupe : 2 vCPU au total)."
  }
}

variable "memory_mib" {
  description = "Mémoire vive en MiB (1024 = 1 GiB). Multiple de 128, la taille des blocs mémoire d'une VM. Quota du groupe : 3072 MiB au total."
  type        = number
  default     = 1024

  validation {
    condition     = var.memory_mib >= 512 && var.memory_mib <= 3072 && var.memory_mib % 128 == 0
    error_message = "memory_mib : multiple de 128 entre 512 et 3072 (ex. 1024, 1536)."
  }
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

variable "image" {
  description = "Image Ubuntu de la VM. Par défaut, Ubuntu 24.04 LTS (noble), variante « cloud » (cloud-init et agent Incus inclus)."
  type        = string
  default     = "images:ubuntu/noble/cloud"

  validation {
    condition     = can(regex("^images:ubuntu/[a-z]+(/cloud)?$", var.image))
    error_message = "image : une image Ubuntu du serveur « images: », ex. images:ubuntu/noble/cloud."
  }
}

variable "timezone" {
  description = "Fuseau horaire réglé par Ansible dans la VM."
  type        = string
  default     = "Europe/Paris"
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

variable "storage_pool" {
  description = "Pool de stockage du disque système (stockage partagé du cluster)."
  type        = string
  default     = "remote"
}
