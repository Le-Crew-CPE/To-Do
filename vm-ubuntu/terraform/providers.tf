# Connexion au cloud : aucune adresse ni aucun secret ici.
# Le provider réutilise le remote « phorge » de la CLI incus (adresse + session SSO),
# créé une fois avec : incus remote add phorge https://iaas.phorge.fr:443 --auth-type=oidc --project groupe5

locals {
  # Sur Mac, la CLI incus range sa configuration dans ~/Library/Application Support/incus,
  # alors que le provider (v1.2) la cherche dans ~/.config/incus (Linux, WSL) : on lui indique le bon dossier.
  incus_config_mac = pathexpand("~/Library/Application Support/incus")
}

provider "incus" {
  config_dir     = fileexists("${local.incus_config_mac}/config.yml") ? local.incus_config_mac : null
  default_remote = var.incus_remote

  # Remote déclaré SANS adresse : le provider prend celle de la CLI et sa session SSO.
  # Sans ce bloc, « default_remote » est ignoré et le provider cherche un Incus local.
  remote {
    name = var.incus_remote
  }
}
