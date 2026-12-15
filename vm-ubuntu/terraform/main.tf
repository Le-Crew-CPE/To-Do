locals {
  instance_name = "vm-${var.owner}"

  # Mémoire en MiB, pour que les tests Ansible comparent avec la réalité.
  memory_mib = endswith(var.memory, "GiB") ? tonumber(trimsuffix(var.memory, "GiB")) * 1024 : tonumber(trimsuffix(var.memory, "MiB"))
}

resource "incus_instance" "vm" {
  name        = local.instance_name
  description = "VM Ubuntu de ${var.owner}, gérée par OpenTofu (vm-ubuntu/). Ne pas modifier à la main."
  type        = "virtual-machine" # les conteneurs sont interdits par le quota du groupe
  image       = var.image
  project     = var.incus_project

  # Profil du groupe : carte réseau sur « net » (OVN) et disque sur « remote » (Ceph).
  profiles = ["default"]

  config = {
    "limits.cpu"           = tostring(var.cpu)
    "limits.memory"        = var.memory
    "cloud-init.user-data" = templatefile("${path.module}/templates/cloud-init.yaml.tftpl", { timezone = var.timezone })
    # Étiquettes libres : qui possède la VM et quel outil la gère.
    "user.owner"      = var.owner
    "user.managed-by" = "opentofu"
  }

  # Remplace le disque du profil (30 GiB) par un disque plus petit, pour ménager le quota du groupe.
  device {
    name = "root"
    type = "disk"
    properties = {
      path = "/"
      pool = var.storage_pool
      size = var.disk_size
    }
  }

  device {
    name = "eth1"
    type = "nic"
    properties = {
      network = incus_network.mon_reseau.name
    }
  }

  # Rend la main seulement quand le premier démarrage (cloud-init) est fini.
  wait_for {
    type = "cloud-init"
  }
}

# Inventaire Ansible généré : une seule source de vérité (ce fichier .tf).
resource "local_file" "ansible_inventory" {
  filename             = "${path.module}/../ansible/inventory/hosts.yml"
  file_permission      = "0644"
  directory_permission = "0755"
  content = templatefile("${path.module}/templates/inventory.yaml.tftpl", {
    name       = incus_instance.vm.name
    remote     = var.incus_remote
    project    = var.incus_project
    ipv4       = incus_instance.vm.ipv4_address
    cpu        = var.cpu
    memory_mib = local.memory_mib
    disk_gib   = tonumber(trimsuffix(var.disk_size, "GiB"))
    timezone   = var.timezone
  })

}

resource "incus_network" "mon_reseau" {
  name        = "net2"
  description = "Réseau créé via OpenTofu"
  type        = "bridge"

  config = {
    "ipv4.address" = "10.217.68.1/24"
    "ipv4.nat"     = "true"
    "ipv6.address" = "none"
  }
}
