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

  # Rend la main seulement quand le premier démarrage (cloud-init) est fini.
  wait_for {
    type = "cloud-init"
  }
}

# Inventaire Ansible généré : les valeurs ne sont écrites qu'une fois, dans les .tf.
resource "local_file" "ansible_inventory" {
  filename             = "${path.module}/../ansible/inventory/hosts.yml"
  file_permission      = "0644"
  directory_permission = "0755"
  content = join("\n", [
    "# Fichier GÉNÉRÉ par OpenTofu (terraform/main.tf) : ne pas modifier à la main.",
    "# Ansible passe par l'API Incus (comme « incus exec ») : ni SSH ni IP publique nécessaires.",
    yamlencode({
      all = {
        children = {
          ubuntu_vms = {
            hosts = {
              (incus_instance.vm.name) = {
                ansible_connection         = "community.general.incus"
                ansible_incus_remote       = var.incus_remote
                ansible_incus_project      = var.incus_project
                ansible_python_interpreter = "/usr/bin/python3"
                base_timezone              = var.timezone
                vm_expected_cpu            = var.cpu
                vm_expected_memory_mib     = var.memory_mib
                vm_expected_disk_gib       = var.disk_gib
                vm_expected_release        = local.ubuntu_release
              }
            }
          }
        }
      }
    }),
  ])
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
