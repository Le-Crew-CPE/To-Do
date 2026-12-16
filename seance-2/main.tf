# SSH key pair used by the Ansible server to manage the other VMs
resource "tls_private_key" "ansible" {
  algorithm = "ED25519"
}

locals {
  project = "groupe5"

  # One entry per VM: the map key is the instance name
  vms = {
    "ansible-server" = {
      description = "Ansible control node"
      user_data = templatefile("${path.module}/yml/cloud-init-ansible.yaml", {
        hostname                = "ansible-server"
        ansible_private_key_b64 = base64encode(tls_private_key.ansible.private_key_openssh)
        docker_host             = "docker-server.incus"
      })
    }

    "docker-server" = {
      description = "Docker machine"
      # SSH server on port 22, accepts the Ansible server's key
      user_data = templatefile("${path.module}/yml/cloud-init-managed.yaml", {
        hostname           = "docker-server"
        ansible_public_key = trimspace(tls_private_key.ansible.public_key_openssh)
      })
    }
  }
}

resource "incus_instance" "vm" {
  for_each = local.vms

  name        = each.key
  project     = local.project
  type        = "virtual-machine"
  image       = var.vm_image
  description = each.value.description
  profiles    = ["default"]

  config = {
    "limits.cpu"    = var.vm_cpu
    "limits.memory" = var.vm_memory

    "cloud-init.user-data" = each.value.user_data
  }
}


/* Une fois les 2 VM initialisées : envoie le playbook sur ansible-server et l'exécute
resource "terraform_data" "install_docker" {
  depends_on = [incus_instance.vm]

  # Relance l'installation si le playbook est modifié
  triggers_replace = filesha256("${path.module}/ansible-playbook/install_docker.yml")

  provisioner "local-exec" {
    command = <<-EOT
      set -e
      R=${var.incus_remote_name}
      P=${local.project}
      # boot-finished est créé à la toute fin du cloud-init (même s'il y a eu des erreurs)
      for vm in ansible-server docker-server; do
        until incus exec $R:$vm --project $P -- test -f /var/lib/cloud/instance/boot-finished 2>/dev/null; do sleep 10; done
      done
      incus file push ${path.module}/ansible-playbook/install_docker.yml $R:ansible-server/home/admin/ansible/install_docker.yml --project $P
      incus exec $R:ansible-server --project $P -- chown admin:admin /home/admin/ansible/install_docker.yml
      incus exec $R:ansible-server --project $P -- su - admin -c 'cd ~/ansible && ansible-playbook install_docker.yml'
    EOT
  }
}
*/