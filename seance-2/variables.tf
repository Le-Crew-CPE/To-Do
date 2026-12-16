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

variable "vm_cpu" {
  description = "Nombre de vCPU"
  type        = number
  default     = 1
}

variable "vm_memory" {
  description = "Mémoire allouée (ex : 1GiB)"
  type        = string
  default     = "1GiB"
}
