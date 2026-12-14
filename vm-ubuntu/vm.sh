#!/usr/bin/env bash
# vm.sh : cycle de vie d'une VM Ubuntu sur l'IaaS Phorge (OpenTofu crée, Ansible configure).
# Chacun gère SA VM (vm-<prénom>, réglé dans terraform/terraform.tfvars) sans toucher à celles des autres.
#
# Usage : ./vm.sh <commande> [--oui] [options OpenTofu]
#
#   verifier          outils installés, connexion à l'IaaS, quota du groupe (ne change rien)
#   plan              montre ce que « deployer » ferait (ne change rien)
#   deployer          crée la VM, ou applique une modification, puis la configure avec Ansible
#   configurer        relance seulement Ansible sur la VM
#   tester            vérifie la VM (consigne, configuration) et que relancer Ansible ne change rien
#   etat              état, IP et ressources de la VM
#   redemarrer        redémarre la VM (nécessaire pour appliquer une BAISSE de RAM ou de CPU)
#   shell             ouvre un terminal root dans la VM
#   instantane [nom]  crée un instantané (point de retour) de la VM
#   restaurer <nom>   ramène la VM à un instantané
#   instantanes       liste les instantanés
#   supprimer         supprime la VM (et seulement elle)
#   qualite           contrôle le code (format, validation, tests, lint) sans toucher au serveur
#
# --oui : ne pas demander de confirmation.
# Les options OpenTofu sont transmises à plan/deployer/supprimer, par exemple :
#   ./vm.sh plan -var memory=1536MiB
#
# Exemple complet :
#   cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # puis mettre son prénom
#   ./vm.sh verifier && ./vm.sh deployer && ./vm.sh tester && ./vm.sh supprimer

set -euo pipefail
cd "$(dirname "$0")"

# Sur Mac, la CLI incus range sa configuration (remotes, session SSO) dans ~/Library/Application Support/incus,
# alors que le provider OpenTofu (v1.2) la cherche dans ~/.config/incus. INCUS_CONF met tout le monde d'accord.
if [ -z "${INCUS_CONF:-}" ] && [ -f "$HOME/Library/Application Support/incus/config.yml" ]; then
  export INCUS_CONF="$HOME/Library/Application Support/incus"
fi

TF_DIR=terraform
TFVARS="$TF_DIR/terraform.tfvars"
PLAN_FILE=vm.tfplan

if [ -t 1 ]; then VERT=$'\e[32m'; ROUGE=$'\e[31m'; JAUNE=$'\e[33m'; GRAS=$'\e[1m'; RAZ=$'\e[0m'; else VERT='' ROUGE='' JAUNE='' GRAS='' RAZ=''; fi
info()   { printf '\n%s\n' "${GRAS}==> $*${RAZ}"; }
ok()     { printf '%s\n' "${VERT}[ok]${RAZ} $*"; }
alerte() { printf '%s\n' "${JAUNE}[attention]${RAZ} $*" >&2; }
echec()  { printf '%s\n' "${ROUGE}[erreur]${RAZ} $*" >&2; exit 1; }
aide()   { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; }

OUI=0
confirmer() { [ "$OUI" = 1 ] && return 0; read -r -p "$1 [o/N] " r; [[ "$r" =~ ^([oO]|[oO][uU][iI]|[yY])$ ]]; }

# Valeur d'une variable de terraform.tfvars, sinon valeur par défaut.
tfvar() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"\{0,1\}\([^\"#]*\)\"\{0,1\}.*/\1/p" "$TFVARS" 2>/dev/null | sed 's/[[:space:]]*$//' | tail -1 | grep . || echo "$2"; }

tf()      { tofu -chdir="$TF_DIR" "$@"; }
playbook() { (cd ansible && ansible-playbook "$@"); }

charger_reglages() {
  [ -f "$TFVARS" ] || echec "$TFVARS absent. Le créer : cp $TF_DIR/terraform.tfvars.example $TFVARS, puis y mettre son prénom (owner)."
  OWNER=$(tfvar owner "")
  [ -n "$OWNER" ] && [ "$OWNER" != prenom ] || echec "Mettre son prénom dans $TFVARS (ligne owner = \"...\")."
  REMOTE=$(tfvar incus_remote phorge)
  PROJECT=$(tfvar incus_project groupe5)
  VM="vm-$OWNER"
  [ -d "$TF_DIR/.terraform" ] || tf init -input=false >/dev/null
}

vm_existe()  { incus info "$REMOTE:$VM" --project "$PROJECT" >/dev/null 2>&1; }
inventaire() { [ -f ansible/inventory/hosts.yml ] || echec "Pas d'inventaire Ansible : déployer d'abord (./vm.sh deployer)."; }

# Après un démarrage, l'agent Incus de la VM met quelques secondes à répondre : on l'attend (3 min max).
attendre_agent() {
  for _ in $(seq 1 60); do
    incus exec "$REMOTE:$VM" --project "$PROJECT" -- true 2>/dev/null && return 0
    sleep 3
  done
  echec "$VM ne répond pas après 3 minutes (voir : ./vm.sh etat)."
}

quota() {
  info "Quota du projet $PROJECT (LIMIT = maximum du groupe, USAGE = déjà pris)"
  incus project info "$REMOTE:$PROJECT"
  info "VM du groupe"
  incus list "$REMOTE:" --project "$PROJECT" -c ns4,user.owner:PROPRIETAIRE
}

# Refuse de créer une VM si le groupe a déjà atteint sa limite d'instances.
verifier_place() {
  vm_existe && return 0
  local limite nb
  limite=$(incus project get "$REMOTE:$PROJECT" limits.instances 2>/dev/null || true)
  nb=$(incus list "$REMOTE:" --project "$PROJECT" -f csv -c n | grep -c . || true)
  if [ -n "$limite" ] && [ "$nb" -ge "$limite" ]; then
    incus list "$REMOTE:" --project "$PROJECT" -c ns,user.owner:PROPRIETAIRE
    echec "Le groupe a déjà $nb VM sur $limite autorisées : attendre qu'une soit supprimée."
  fi
  ok "place disponible : $nb VM sur ${limite:-?} dans le projet $PROJECT"
}

cmd_verifier() {
  info "Outils"
  local outil
  for outil in tofu incus ansible-playbook; do
    command -v "$outil" >/dev/null || echec "$outil n'est pas installé (voir README.md, Prérequis)."
    ok "$outil : $(command -v "$outil")"
  done
  charger_reglages
  info "Connexion à l'IaaS"
  incus remote list -f csv | grep -q "^${REMOTE}[ ,]" || echec "remote « $REMOTE » absent : incus remote add $REMOTE https://iaas.phorge.fr:443 --auth-type=oidc --project $PROJECT"
  ok "connecté en tant que $(incus info "$REMOTE:" | sed -n 's/^ *auth_user_name: //p')"
  ok "ma VM sera : $VM"
  quota
}

cmd_plan() {
  charger_reglages
  tf plan -input=false "$@"
}

cmd_deployer() {
  charger_reglages
  verifier_place
  info "Plan : ce qui va être créé ou modifié"
  tf plan -input=false -out="$PLAN_FILE" "$@"
  confirmer "Appliquer ce plan sur l'IaaS ?" || { rm -f "$TF_DIR/$PLAN_FILE"; echo "Annulé : rien n'a été changé."; exit 0; }
  # Incus ajoute de la RAM ou des vCPU à chaud, mais n'en retire qu'au redémarrage.
  local taille_modifiee=0
  tf show -no-color "$PLAN_FILE" | grep -Eq '"limits\.(memory|cpu)" += .* -> ' && taille_modifiee=1
  info "Création / mise à jour de $VM (OpenTofu)"
  tf apply -input=false "$PLAN_FILE"
  rm -f "$TF_DIR/$PLAN_FILE"
  cmd_configurer
  cmd_etat
  if [ "$taille_modifiee" = 1 ]; then
    alerte "CPU ou RAM modifiés : une hausse s'applique tout de suite, une BAISSE seulement au redémarrage (./vm.sh redemarrer)."
  fi
}

cmd_redemarrer() {
  charger_reglages
  vm_existe || echec "$VM n'existe pas."
  info "Redémarrage de $VM"
  incus restart "$REMOTE:$VM" --project "$PROJECT"
  attendre_agent
  ok "$VM redémarrée et prête"
}

cmd_configurer() {
  charger_reglages
  inventaire
  info "Configuration de $VM (Ansible)"
  playbook site.yml
}

cmd_tester() {
  charger_reglages
  inventaire
  info "Vérification de $VM"
  playbook verify.yml
  info "Idempotence : relancer la configuration ne doit rien changer"
  local sortie
  sortie=$(playbook site.yml | tee /dev/stderr)
  grep -Eq "^${VM}[[:space:]]+:.*changed=0[[:space:]]+unreachable=0[[:space:]]+failed=0" <<<"$sortie" \
    || echec "la 2e exécution d'Ansible a encore changé quelque chose (voir le récapitulatif ci-dessus)."
  ok "Ansible est idempotent (changed=0)"
  ok "Tous les tests sont passés."
}

cmd_etat() {
  charger_reglages
  info "État de $VM"
  if vm_existe; then
    incus list "$REMOTE:" --project "$PROJECT" -c nsL4,limits.cpu:CPU,limits.memory:RAM "^$VM\$"
    tf output
  else
    echo "$VM n'existe pas."
  fi
}

cmd_shell() {
  charger_reglages
  vm_existe || echec "$VM n'existe pas."
  exec incus exec "$REMOTE:$VM" --project "$PROJECT" -- bash -l
}

cmd_instantane() {
  charger_reglages
  local nom="${1:-avant-$(date +%Y%m%d-%H%M%S)}"
  incus snapshot create "$REMOTE:$VM" "$nom" --project "$PROJECT"
  ok "instantané « $nom » créé. Pour y revenir : ./vm.sh restaurer $nom"
}

cmd_restaurer() {
  charger_reglages
  [ -n "${1:-}" ] || echec "Préciser l'instantané : ./vm.sh restaurer <nom> (liste : ./vm.sh instantanes)"
  confirmer "Ramener $VM à l'instantané « $1 » (les changements faits depuis seront perdus) ?" || exit 0
  incus snapshot restore "$REMOTE:$VM" "$1" --project "$PROJECT"
  attendre_agent
  ok "$VM ramenée à « $1 »"
}

cmd_instantanes() {
  charger_reglages
  incus snapshot list "$REMOTE:$VM" --project "$PROJECT"
}

cmd_supprimer() {
  charger_reglages
  info "Suppression de $VM (seulement les ressources de ce dossier)"
  if [ "$OUI" = 1 ]; then tf destroy -input=false -auto-approve "$@"; else tf destroy -input=false "$@"; fi
  ok "$VM supprimée : sa place est libérée pour le groupe."
  quota
}

cmd_qualite() {
  info "OpenTofu : format, validation, tests (hors ligne)"
  tofu fmt -check -recursive "$TF_DIR" && ok "format"
  tf init -input=false -backend=false >/dev/null
  tf validate
  tf test
  info "Ansible : syntaxe et bonnes pratiques"
  local sortie
  sortie=$(cd ansible && ansible-playbook -i localhost, --syntax-check site.yml verify.yml 2>&1) || { echo "$sortie"; echec "erreur de syntaxe Ansible"; }
  ok "syntaxe des playbooks"
  if command -v ansible-lint >/dev/null; then
    # ansible-lint a souvent sa propre installation : on lui montre les collections d'Ansible (community.general).
    local collections
    collections=$(ansible-galaxy collection list community.general --format json 2>/dev/null | python3 -c 'import json,sys; print(list(json.load(sys.stdin))[0])' 2>/dev/null || true)
    (cd ansible && ANSIBLE_COLLECTIONS_PATH="${collections%/ansible_collections}" ansible-lint --offline site.yml verify.yml) && ok "ansible-lint"
  else
    alerte "ansible-lint absent : contrôle sauté"
  fi
  if command -v yamllint >/dev/null; then yamllint -c ansible/.yamllint ansible && ok "yamllint"; else alerte "yamllint absent : contrôle sauté"; fi
  if command -v shellcheck >/dev/null; then shellcheck "$0" && ok "shellcheck"; else alerte "shellcheck absent : contrôle sauté"; fi
}

# --- Lecture de la commande et des options ---------------------------------
COMMANDE="${1:-aide}"
[ $# -gt 0 ] && shift
ARGS=()
for a in "$@"; do
  if [ "$a" = --oui ]; then OUI=1; else ARGS+=("$a"); fi
done

case "$COMMANDE" in
  verifier|plan|deployer|configurer|tester|etat|redemarrer|shell|instantane|restaurer|instantanes|supprimer|qualite)
    "cmd_$COMMANDE" ${ARGS[@]+"${ARGS[@]}"} ;;
  aide|-h|--help) aide ;;
  *) aide; echec "commande inconnue : $COMMANDE" ;;
esac
