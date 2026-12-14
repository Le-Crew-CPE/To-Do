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
    condition     = incus_instance.vm.config["limits.cpu"] == "1" && incus_instance.vm.config["limits.memory"] == "1GiB"
    error_message = "La consigne demande 1 vCPU et 1 GiB de RAM."
  }
  assert {
    condition     = startswith(incus_instance.vm.image, "images:ubuntu/")
    error_message = "La consigne demande Ubuntu."
  }
}

run "rejects_invalid_owner" {
  command = plan
  variables {
    owner = "Martial Laubier"
  }
  expect_failures = [var.owner]
}

run "rejects_memory_above_group_quota" {
  command = plan
  variables {
    memory = "4GiB"
  }
  expect_failures = [var.memory]
}

run "rejects_cpu_above_group_quota" {
  command = plan
  variables {
    cpu = 3
  }
  expect_failures = [var.cpu]
}
