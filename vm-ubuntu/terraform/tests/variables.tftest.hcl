# Tests hors ligne (providers simulés) : « tofu test » depuis terraform/.
# Ils vérifient que la configuration respecte la consigne et refuse ce qui dépasserait le quota.

mock_provider "incus" {}
mock_provider "local" {}

variables {
  owner = "test"
}

run "defaults_match_the_assignment" {
  command = plan

  assert {
    condition     = incus_instance.vm.name == "vm-test"
    error_message = "La VM doit s'appeler vm-<owner>."
  }
  assert {
    condition     = incus_instance.vm.type == "virtual-machine"
    error_message = "Le quota interdit les conteneurs : il faut une VM."
  }
  assert {
    condition     = incus_instance.vm.config["limits.cpu"] == "1" && incus_instance.vm.config["limits.memory"] == "1024MiB"
    error_message = "La consigne demande 1 vCPU et 1 GiB de RAM."
  }
  assert {
    condition     = startswith(incus_instance.vm.image, "images:ubuntu/")
    error_message = "La consigne demande Ubuntu."
  }
  assert {
    condition     = one([for d in incus_instance.vm.device : d.properties.size if d.name == "root"]) == "10GiB"
    error_message = "Le disque système doit faire 10 GiB par défaut."
  }
}

run "inventory_carries_expected_values" {
  command = plan

  assert {
    condition     = strcontains(local_file.ansible_inventory.content, "\"vm-test\":")
    error_message = "L'inventaire Ansible doit contenir la VM."
  }
  assert {
    condition     = strcontains(local_file.ansible_inventory.content, "\"vm_expected_memory_mib\": 1024")
    error_message = "L'inventaire doit transmettre la RAM attendue aux tests Ansible."
  }
  assert {
    condition     = strcontains(local_file.ansible_inventory.content, "\"vm_expected_release\": \"noble\"")
    error_message = "L'inventaire doit transmettre la version d'Ubuntu attendue."
  }
}

run "rejects_placeholder_owner" {
  command = plan
  variables {
    owner = "prenom"
  }
  expect_failures = [var.owner]
}

run "rejects_invalid_owner" {
  command = plan
  variables {
    owner = "Martial Laubier"
  }
  expect_failures = [var.owner]
}

run "rejects_owner_ending_with_dash" {
  command = plan
  variables {
    owner = "bob-"
  }
  expect_failures = [var.owner]
}

run "rejects_memory_above_group_quota" {
  command = plan
  variables {
    memory_mib = 4096
  }
  expect_failures = [var.memory_mib]
}

run "rejects_cpu_above_group_quota" {
  command = plan
  variables {
    cpu = 3
  }
  expect_failures = [var.cpu]
}

run "rejects_oversized_disk" {
  command = plan
  variables {
    disk_gib = 50
  }
  expect_failures = [var.disk_gib]
}

run "rejects_non_ubuntu_image" {
  command = plan
  variables {
    image = "images:debian/12/cloud"
  }
  expect_failures = [var.image]
}
