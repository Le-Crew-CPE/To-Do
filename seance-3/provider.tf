provider "incus" {
  config_dir     = pathexpand("~/.config/incus")
  default_remote = "phorge"

  remote {
    name                = "phorge"
    address             = "https://iaas.phorge.fr:443"
    authentication_type = "oidc"
  }
}