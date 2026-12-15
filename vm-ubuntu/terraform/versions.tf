terraform {
  # OpenTofu (commande « tofu ») ; le code reste compatible Terraform.
  required_version = ">= 1.8.0"

  required_providers {
    # Pilote l'API Incus de l'IaaS Phorge.
    incus = {
      source  = "lxc/incus"
      version = "~> 1.2.1"
    }
    # Écrit l'inventaire Ansible à partir de ce qui a été créé.
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}
