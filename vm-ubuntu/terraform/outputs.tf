output "instance_name" {
  description = "Nom de la VM sur l'IaaS."
  value       = incus_instance.vm.name
}

output "ipv4_address" {
  description = "Adresse IPv4 privée de la VM (réseau « net » du groupe)."
  value       = incus_instance.vm.ipv4_address
}

output "status" {
  description = "État de la VM (Running, Stopped…)."
  value       = incus_instance.vm.status
}

output "resources" {
  description = "Ressources réservées sur le quota du groupe."
  value = {
    cpu        = var.cpu
    memory_mib = var.memory_mib
    disk_gib   = var.disk_gib
  }
}

output "shell_command" {
  description = "Commande pour ouvrir un terminal root dans la VM."
  value       = "incus exec ${var.incus_remote}:${incus_instance.vm.name} --project ${var.incus_project} -- bash"
}
