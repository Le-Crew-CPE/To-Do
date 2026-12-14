# Aucune adresse ni aucun secret ici : le provider réutilise le remote déjà
# configuré dans la CLI incus (adresse + connexion SSO), créé une fois avec :
#   incus remote add phorge https://iaas.phorge.fr:443 --auth-type=oidc --project groupe5
#
# Le provider lit la configuration de la CLI dans ~/.config/incus (Linux, WSL),
# ou dans le dossier donné par la variable d'environnement INCUS_CONF :
#   Mac     : INCUS_CONF="$HOME/Library/Application Support/incus"  (fait automatiquement par vm.sh)
#   Windows : $env:INCUS_CONF = "$env:APPDATA\incus"
provider "incus" {
  default_remote = var.incus_remote

  # Remote déclaré SANS adresse : le provider prend celle de la CLI et sa session SSO.
  # Sans ce bloc, « default_remote » est ignoré et le provider cherche un Incus local.
  remote {
    name = var.incus_remote
  }
}
