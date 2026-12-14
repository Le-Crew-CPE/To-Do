locals {
  instance_name = "vm-${var.owner}"

  # Nom de code de la version d'Ubuntu (noble = 24.04 LTS), vérifié par Ansible.
  ubuntu_release = regex("^images:ubuntu/([a-z]+)", var.image)[0]
}

resource "incus_instance" "vm" {
  name        = local.instance_name
  description = "VM Ubuntu de ${var.owner}, gérée par OpenTofu (vm-ubuntu/). Ne pas modifier à la main."
  type        = "virtual-machine" # les conteneurs sont interdits par le quota du groupe
  image       = var.image
  project     = var.incus_project

  # Profil du groupe : carte réseau sur le réseau privé « net », disque sur le stockage « remote ».
  profiles = ["default"]

  config = {
    "limits.cpu"    = tostring(var.cpu)
    "limits.memory" = "${var.memory_mib}MiB"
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
      size = "${var.disk_gib}GiB"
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
