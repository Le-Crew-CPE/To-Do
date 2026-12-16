terraform {
  required_providers {
    incus = {
      source = "lxc/incus"
    }
    tls = {
      source = "hashicorp/tls"
    }
  }
}