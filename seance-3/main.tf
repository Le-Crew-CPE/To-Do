locals {
  vm_specs = {
    server-k3s = {
      cpu    = 1
      memory = "512MiB"
    }
    client-k3s = {
      cpu    = 1
      memory = "512MiB"
    }
  }
}

moved {
  from = incus_instance.vm
  to   = incus_instance.vm["server-k3s"]
}

resource "incus_instance" "vm" {
  for_each = local.vm_specs

  name        = each.key
  description = "VM Ubuntu pour le cluster Kubernetes K3s"
  type        = "virtual-machine" # les conteneurs sont interdits par le quota du groupe
  image       = var.image
  project     = var.project

  # Profil du groupe : carte réseau sur « net » (OVN) et disque sur « remote » (Ceph).
  profiles = ["default"]

  config = {
    "limits.cpu"      = tostring(each.value.cpu)
    "limits.memory"   = each.value.memory
    "user.managed-by" = "opentofu"
    "cloud-init.user-data" = templatefile("${path.module}/yml/cloud-init-kubernetes.yaml", {
      hostname = each.key
    })
  }

  # Remplace le disque du profil (30 GiB) par un disque plus petit, pour ménager le quota du groupe.
  device {
    name = "root"
    type = "disk"
    properties = {
      path = "/"
      pool = var.storage_pool
      size = "${var.disk_gib}GiB"
    }
  }

  # Rend la main seulement quand le premier démarrage (cloud-init) est fini.
  wait_for {
    type = "cloud-init"
  }
}
