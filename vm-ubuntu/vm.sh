#!/usr/bin/env bash
# vm.sh : cycle de vie d'une VM Ubuntu sur l'IaaS Phorge (OpenTofu crée, Ansible configure).
# Chacun gère SA VM (vm-<prénom>, réglé dans terraform/terraform.tfvars) sans toucher à celles des autres.
#
# Usage : ./vm.sh                                      menu interactif (tableau de bord)
#         ./vm.sh <commande> [--oui] [-var nom=valeur]
#
# Chaque commande affiche en bleu les vraies commandes OpenTofu, Ansible et Incus qu'elle lance.
#
#   menu                    tableau de bord : état de ma VM, réglages, quota, et toutes les actions
#   verifier                outils, collection Ansible, connexion à l'IaaS, quota du groupe (ne change rien)
#   plan                    montre ce que « deployer » ferait (ne change rien)
#   deployer                crée la VM, ou applique une modification, puis la configure avec Ansible
#   configurer              relance seulement Ansible (ex. après un échec de la configuration)
#   tester                  vérifie la VM (consigne, configuration) et que relancer Ansible ne change rien
#   etat                    état, IP et ressources de la VM
#   redemarrer              redémarre la VM (nécessaire pour appliquer une BAISSE de RAM ou de CPU)
#   shell                   ouvre un terminal root dans la VM
#   instantane [nom]        crée un instantané (point de retour : disque et configuration)
#   restaurer <nom>         ramène la VM à un instantané
#   lister-instantanes      liste les instantanés de la VM
#   supprimer               supprime la VM (et seulement elle)
#   qualite                 contrôle le code (format, validation, tests, lint) sans toucher au serveur
#
# --oui            ne pas demander de confirmation
# -var nom=valeur  remplace un réglage le temps d'une commande, ex. : ./vm.sh plan -var memory_mib=1536
#
# Exemple complet :
#   cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # puis y mettre son prénom
#   ./vm.sh verifier && ./vm.sh deployer && ./vm.sh tester && ./vm.sh supprimer

set -euo pipefail
unset CDPATH
cd -- "$(dirname -- "$0")"
SELF=$(basename -- "$0")

TF_DIR=terraform
PLAN_FILE=vm.tfplan

if [ -t 1 ]; then VERT=$'\e[32m'; ROUGE=$'\e[31m'; JAUNE=$'\e[33m'; BLEU=$'\e[36m'; GRAS=$'\e[1m'; RAZ=$'\e[0m'; else VERT='' ROUGE='' JAUNE='' BLEU='' GRAS='' RAZ=''; fi
info()   { printf '\n%s\n' "${GRAS}==> $*${RAZ}"; }
montrer() { printf '%s\n' "${BLEU}\$ $*${RAZ}" >&2; } # la vraie commande lancée, pour comprendre (et pour l'oral)
ok()     { printf '%s\n' "${VERT}[ok]${RAZ} $*"; }
alerte() { printf '%s\n' "${JAUNE}[attention]${RAZ} $*" >&2; }
echec()  { printf '%s\n' "${ROUGE}[erreur]${RAZ} $*" >&2; exit 1; }
aide()   { sed -n '2,/^$/p' "$SELF" | sed 's/^# \{0,1\}//'; }

# Bandeau de fin bien visible : vert (terminé), rouge (échec), jaune (annulé / rien à faire).
bandeau() {
  local couleur=$1 titre=$2 detail=${3:-}
  local ligne="════════════════════════════════════════════════════════════════════"
  printf '\n%s\n' "${couleur}${GRAS}$ligne"
  printf '  %s\n' "$titre"
  [ -n "$detail" ] && printf '  %s\n' "$detail"
  printf '%s\n' "$ligne${RAZ}"
}
duree() { local s=$((SECONDS - $1)); if [ "$s" -ge 60 ]; then printf '%d min %02d s' $((s / 60)) $((s % 60)); else printf '%d s' "$s"; fi; }
# Résumé d'une ligne de la VM : état, CPU, RAM, IP.
resume_vm() {
  local l etat ip cpu ram
  l=$(incus list "$REMOTE:" --project "$PROJECT" -f csv -c s,limits.cpu,limits.memory,4 "^${VM}\$" 2>/dev/null) || l=""
  IFS=, read -r etat cpu ram ip <<<"$l"
  printf '%s · %s vCPU · %s de RAM · IP %s' "${etat:-?}" "${cpu:-?}" "${ram:-?}" "${ip%% *}"
}

confirmer() {
  [ "$OUI" = 1 ] && return 0
  local r
  read -r -p "$1 [o/N] " r
  [[ "$r" =~ ^([oO]|[oO][uU][iI]|[yY])$ ]]
}

tf()       { tofu -chdir="$TF_DIR" "$@"; }                         # appels internes (silencieux)
tfv()      { montrer "tofu -chdir=$TF_DIR $*"; tf "$@"; }               # appels montrés à l'écran
incusv()   { montrer "incus $*"; incus "$@"; }
# ANSIBLE_CONFIG et -i explicites : sous WSL, Ansible ignore un ansible.cfg situé dans un dossier ouvert à tous (/mnt/c).
playbook() {
  montrer "cd ansible && ansible-playbook -i inventory/hosts.yml $*"
  (cd ansible && ANSIBLE_CONFIG="$PWD/ansible.cfg" ansible-playbook -i inventory/hosts.yml "$@")
}

case "$PWD" in
  /mnt/[a-z]/*) alerte "Dépôt sur un disque Windows (/mnt/…) : le cloner dans ~ sous WSL (droits et fins de ligne)." ;;
esac

# --- Réglages et connexion ---------------------------------------------------
REGLAGES_CHARGES=0
charger_reglages() {
  [ "$REGLAGES_CHARGES" = 1 ] && return 0
  if [ ! -f "$TF_DIR/terraform.tfvars" ] && [ -z "${TF_VAR_owner:-}" ] \
     && ! printf '%s\n' ${TF_VARS_ARGS[@]+"${TF_VARS_ARGS[@]}"} | grep -Eq '(^|-var=)owner='; then
    echec "Réglages absents : cp $TF_DIR/terraform.tfvars.example $TF_DIR/terraform.tfvars, puis y remplacer « prenom » par son prénom."
  fi
  [ -d "$TF_DIR/.terraform" ] || tf init -input=false >/dev/null
  # Valeurs calculées par OpenTofu lui-même (fichier, -var, TF_VAR_…) : pas de relecture approximative du HCL.
  local sortie erreurs
  erreurs=$(mktemp)
  # shellcheck disable=SC2016 # ${…} est ici une interpolation OpenTofu, pas bash
  sortie=$(tf console -no-color ${TF_VARS_ARGS[@]+"${TF_VARS_ARGS[@]}"} \
    <<<'"${local.instance_name} ${var.incus_remote} ${var.incus_project} ${var.image} ${var.cpu} ${var.memory_mib} ${var.disk_gib}"' \
    2>"$erreurs") || true
  if grep -q 'Error' "$erreurs"; then
    cat "$erreurs" >&2; rm -f "$erreurs"
    echec "Réglage refusé (voir ci-dessus) : corriger terraform/terraform.tfvars."
  fi
  rm -f "$erreurs"
  read -r VM REMOTE PROJECT IMAGE CPU MEMOIRE DISQUE <<<"$(tail -1 <<<"$sortie" | tr -d '"')"
  [[ "$VM" == vm-* ]] || echec "Impossible de lire les réglages avec OpenTofu."
  REGLAGES_CHARGES=1
  session
}

# Appel AFFICHÉ volontairement : si la session SSO a expiré, la CLI montre ici le lien « URL: … / Code: … » à ouvrir.
session() {
  printf '%s' "Connexion à $REMOTE, projet $PROJECT : limite du groupe = " >&2
  incus project get "$REMOTE:$PROJECT" limits.instances >&2 \
    || echec "IaaS injoignable ou session refusée. Vérifier : incus remote list, puis incus list $REMOTE: (et ouvrir le lien de connexion s'il s'affiche)."
}

vm_existe() {
  local nom
  nom=$(incus list "$REMOTE:" --project "$PROJECT" -f csv -c n "^${VM}\$") || echec "Impossible d'interroger $REMOTE."
  [ -n "$nom" ]
}
vm_dans_etat() { tf state list 2>/dev/null | grep -qx 'incus_instance.vm'; }
# Garde-fou des commandes qui visent la VM par son nom : seulement celle créée depuis CE dossier.
vm_geree() {
  vm_dans_etat && [ "$(tf output -raw instance_name 2>/dev/null)" = "$VM" ] \
    || echec "$VM n'est pas gérée par ce dossier (absente de l'état OpenTofu) : commande refusée pour ne pas toucher à la VM d'un autre."
}
inventaire() { [ -f ansible/inventory/hosts.yml ] || echec "Pas d'inventaire Ansible : déployer d'abord (./vm.sh deployer)."; }

# Collection Ansible installée dans le projet (version figée dans ansible/requirements.yml), une seule fois.
preparer_collections() {
  [ -d ansible/collections/ansible_collections/community/general ] && return 0
  info "Installation de la collection Ansible community.general dans ansible/collections/ (une seule fois)"
  (cd ansible && ansible-galaxy collection install --force -r requirements.yml -p collections) \
    || echec "Installation de community.general impossible (réseau ?)."
}

# Après un démarrage, l'agent Incus de la VM met quelques secondes à répondre : on l'attend (3 min max).
attendre_agent() {
  for _ in $(seq 1 60); do
    incus exec "$REMOTE:$VM" --project "$PROJECT" -- true </dev/null 2>/dev/null && return 0
    sleep 3
  done
  echec "$VM ne répond pas après 3 minutes (voir : ./vm.sh etat)."
}

quota() {
  info "Quota du projet $PROJECT (LIMIT = maximum du groupe, USAGE = déjà pris)"
  incusv project info "$REMOTE:$PROJECT"
  info "VM du groupe"
  incusv list "$REMOTE:" --project "$PROJECT" -c ns4,user.owner:PROPRIETAIRE
}

# Refuse de créer une VM si le groupe a déjà atteint sa limite d'instances.
verifier_place() {
  local limite liste nb
  limite=$(incus project get "$REMOTE:$PROJECT" limits.instances) || echec "Impossible de lire le quota."
  liste=$(incus list "$REMOTE:" --project "$PROJECT" -f csv -c n) || echec "Impossible de lister les VM."
  nb=$(grep -c . <<<"$liste" || true)
  if [ -n "$limite" ] && [ "$nb" -ge "$limite" ]; then
    incus list "$REMOTE:" --project "$PROJECT" -c ns,user.owner:PROPRIETAIRE
    echec "Le groupe a déjà $nb VM sur $limite autorisées : attendre qu'une soit supprimée."
  fi
  ok "place disponible : $nb VM sur ${limite:-?} dans le projet $PROJECT"
}

# --- Commandes ---------------------------------------------------------------
cmd_verifier() {
  info "Outils"
  local outil
  for outil in tofu incus ansible-playbook ansible-galaxy; do
    command -v "$outil" >/dev/null || echec "$outil n'est pas installé (voir README.md, Installation)."
  done
  ok "OpenTofu $(tofu version | sed -n '1s/^OpenTofu v//p'), Incus $(incus --version), $(ansible-playbook --version 2>/dev/null | head -1)"
  [ "$(incus --version | cut -d. -f1)" -ge 6 ] || alerte "client incus $(incus --version) ancien : installer une version 6 ou plus (voir README.md)."
  preparer_collections
  ok "collection community.general $(sed -n 's/.*version: *"\{0,1\}\([0-9.]*\).*/\1/p' ansible/requirements.yml)"
  charger_reglages
  ok "connecté en tant que $(incus info "$REMOTE:" | sed -n 's/^ *auth_user_name: //p')"
  ok "ma VM : $VM"
  quota
}

cmd_plan() {
  charger_reglages
  tfv plan -input=false "$@"
}

cmd_deployer() {
  charger_reglages
  preparer_collections # avant de créer quoi que ce soit : une VM sans configuration occuperait le quota pour rien
  local nouvelle=0 rc=0 taille=0
  if ! vm_dans_etat; then
    if vm_existe; then
      echec "$VM existe déjà sur l'IaaS mais pas dans l'état OpenTofu de ce dossier (nouveau clone, autre PC, état perdu).
  Si c'est bien la vôtre, la reprendre sans la recréer :
    tofu -chdir=terraform import incus_instance.vm '$REMOTE:$PROJECT/$VM,image=$IMAGE'
  Sinon, choisir un autre owner."
    fi
    verifier_place
    nouvelle=1
  fi
  trap 'rm -f "$TF_DIR/$PLAN_FILE"' EXIT
  local debut=$SECONDS
  info "Étape 1/3 : plan (ce qui va être créé ou modifié)"
  tfv plan -input=false -detailed-exitcode -out="$PLAN_FILE" "$@" || rc=$?
  case "$rc" in
    0) ok "Rien à changer côté IaaS : la VM correspond déjà au code." ;;
    2)
      grep -Eq '"limits\.(memory|cpu)" += .* -> ' <<<"$(tf show -no-color "$PLAN_FILE")" && taille=1
      if ! confirmer "Appliquer ce plan sur l'IaaS ?"; then
        bandeau "$JAUNE" "↩️  ANNULÉ : rien n'a été changé sur l'IaaS."
        exit 0
      fi
      info "Étape 2/3 : OpenTofu applique le plan sur l'IaaS"
      tfv apply -input=false "$PLAN_FILE"
      ;;
    *) echec "Le plan a échoué (voir ci-dessus)." ;;
  esac
  info "Étape 3/3 : Ansible configure la VM"
  # À la création seulement : mise à jour complète des paquets (et redémarrage si le noyau l'exige).
  if [ "$nouvelle" = 1 ]; then cmd_configurer -e base_upgrade=true; else cmd_configurer; fi
  if [ "$taille" = 1 ]; then
    alerte "CPU ou RAM modifiés : une hausse s'applique tout de suite, une BAISSE seulement au redémarrage (./vm.sh redemarrer)."
  fi
  if [ "$nouvelle" = 1 ]; then
    bandeau "$VERT" "✅ TERMINÉ : $VM créée et configurée en $(duree "$debut")" "$(resume_vm)"
  elif [ "$rc" = 2 ]; then
    bandeau "$VERT" "✅ TERMINÉ : modifications appliquées à $VM en $(duree "$debut")" "$(resume_vm)"
  else
    bandeau "$VERT" "✅ TERMINÉ : rien à changer, $VM est déjà conforme au code" "$(resume_vm)"
  fi
}

cmd_configurer() {
  charger_reglages
  inventaire
  preparer_collections
  info "Configuration de $VM (Ansible)"
  playbook site.yml "$@"
}

cmd_tester() {
  charger_reglages
  inventaire
  preparer_collections
  info "Vérification de $VM"
  playbook verify.yml
  info "Idempotence (1/2) : un passage d'Ansible remet la VM en conformité si besoin"
  playbook site.yml >/dev/null
  info "Idempotence (2/2) : un nouveau passage ne doit plus rien changer"
  local sortie
  sortie=$(playbook site.yml | tee /dev/stderr)
  grep -Eq "^${VM}[[:space:]]+:.*changed=0[[:space:]]+unreachable=0[[:space:]]+failed=0" <<<"$sortie" \
    || echec "Le 2e passage d'Ansible a encore changé quelque chose (voir le récapitulatif ci-dessus)."
  ok "Ansible est idempotent (changed=0)"
  bandeau "$VERT" "✅ TOUS LES TESTS SONT PASSÉS" "$(resume_vm)"
}

cmd_etat() {
  charger_reglages
  info "État de $VM"
  if vm_existe; then
    incusv list "$REMOTE:" --project "$PROJECT" -c nsL4,limits.cpu:CPU,limits.memory:RAM "^${VM}\$"
    if vm_dans_etat; then tfv output; else alerte "$VM n'est pas dans l'état OpenTofu de ce dossier."; fi
  else
    echo "$VM n'existe pas."
  fi
}

cmd_redemarrer() {
  charger_reglages
  vm_geree
  info "Redémarrage de $VM"
  incusv restart "$REMOTE:$VM" --project "$PROJECT"
  attendre_agent
  bandeau "$VERT" "✅ TERMINÉ : $VM redémarrée et prête" "$(resume_vm)"
}

cmd_shell() {
  charger_reglages
  vm_geree
  montrer "incus exec $REMOTE:$VM --project $PROJECT -- bash -l   (exit pour sortir)"
  exec incus exec "$REMOTE:$VM" --project "$PROJECT" -- bash -l
}

cmd_instantane() {
  charger_reglages
  vm_geree
  local nom="${1:-avant-$(date +%Y%m%d-%H%M%S)}"
  incusv snapshot create "$REMOTE:$VM" "$nom" --project "$PROJECT"
  ok "instantané « $nom » créé. Pour y revenir : ./$SELF restaurer $nom"
}

cmd_restaurer() {
  charger_reglages
  vm_geree
  [ -n "${1:-}" ] || echec "Préciser l'instantané : ./$SELF restaurer <nom> (liste : ./$SELF lister-instantanes)"
  confirmer "Ramener $VM à l'instantané « $1 » (les changements faits depuis seront perdus) ?" || { echo "Annulé."; exit 0; }
  incusv snapshot restore "$REMOTE:$VM" "$1" --project "$PROJECT"
  attendre_agent
  ok "$VM ramenée à « $1 »"
  alerte "La configuration de la VM (CPU, RAM) revient aussi à l'instantané : ./$SELF plan montre l'écart éventuel avec OpenTofu."
}

cmd_lister_instantanes() {
  charger_reglages
  vm_geree
  incusv snapshot list "$REMOTE:$VM" --project "$PROJECT"
}

cmd_supprimer() {
  charger_reglages
  if ! vm_dans_etat; then
    if vm_existe; then
      echec "$VM existe sur l'IaaS mais pas dans l'état OpenTofu de ce dossier : rien n'est supprimé.
  Si c'est bien la vôtre : incus delete $REMOTE:$VM --project $PROJECT --force"
    fi
    ok "Rien à supprimer : aucune VM n'est gérée par ce dossier."
    return 0
  fi
  trap 'rm -f "$TF_DIR/$PLAN_FILE"' EXIT
  info "Suppression de $VM (seulement les ressources de ce dossier)"
  tfv plan -destroy -input=false -out="$PLAN_FILE" "$@"
  if ! confirmer "Supprimer définitivement $VM ?"; then
    bandeau "$JAUNE" "↩️  ANNULÉ : rien n'a été supprimé."
    exit 0
  fi
  local debut=$SECONDS
  tfv apply -input=false "$PLAN_FILE"
  vm_existe && echec "$VM existe encore sur l'IaaS : vérifier avec ./$SELF etat."
  quota
  bandeau "$VERT" "✅ TERMINÉ : $VM supprimée en $(duree "$debut"), sa place est rendue au groupe"
}

syntaxe_ansible() { (cd ansible && ANSIBLE_CONFIG="$PWD/ansible.cfg" ansible-playbook -i localhost, --syntax-check site.yml verify.yml >/dev/null 2>&1); }
lint_ansible()    { (cd ansible && ANSIBLE_CONFIG="$PWD/ansible.cfg" ansible-lint --offline --profile production site.yml verify.yml); }

cmd_qualite() {
  local ko=0
  verif() {
    local nom=$1
    shift
    if "$@"; then ok "$nom"; else alerte "$nom : ÉCHEC"; ko=$((ko + 1)); fi
  }
  info "OpenTofu : format, validation, tests (hors ligne)"
  tf init -input=false -backend=false >/dev/null
  verif "format (tofu fmt)" tofu fmt -check -recursive "$TF_DIR"
  verif "validation (tofu validate)" tf validate -no-color
  verif "tests (tofu test)" tf test -no-color
  info "Ansible : syntaxe et bonnes pratiques"
  preparer_collections
  verif "syntaxe des playbooks" syntaxe_ansible
  if command -v ansible-lint >/dev/null; then
    verif "ansible-lint (profil production)" lint_ansible
  else
    alerte "ansible-lint absent : contrôle sauté"
  fi
  if command -v yamllint >/dev/null; then verif "yamllint" yamllint -c ansible/.yamllint ansible; else alerte "yamllint absent : contrôle sauté"; fi
  if command -v shellcheck >/dev/null; then verif "shellcheck" shellcheck "$SELF"; else alerte "shellcheck absent : contrôle sauté"; fi
  [ "$ko" -eq 0 ] || echec "$ko contrôle(s) en échec."
  ok "Tous les contrôles qualité sont passés."
}

# --- Menu interactif (tableau de bord) ---------------------------------------
# Écrit « variable = valeur » dans terraform.tfvars (remplace la ligne si elle existe, sinon l'ajoute).
regler() {
  local f="$TF_DIR/terraform.tfvars"
  if grep -Eq "^[[:space:]]*$1[[:space:]]*=" "$f"; then
    sed -i.bak -E "s|^[[:space:]]*$1[[:space:]]*=.*|$1 = $2|" "$f" && rm -f "$f.bak"
  else
    printf '%s = %s\n' "$1" "$2" >>"$f"
  fi
  tofu fmt "$f" >/dev/null 2>&1 || true # garde le fichier aligné proprement
}

# printf compte les octets, pas les lettres : on complète à la main pour bien aligner les accents.
pad() { local t=$1 n=$2; printf '%s%*s' "$t" $((n > ${#t} ? n - ${#t} : 0)) ''; }

tableau_de_bord() {
  local etat quota instances cpu ram
  etat=$(incus list "$REMOTE:" --project "$PROJECT" -f csv -c s4 "^${VM}\$" 2>/dev/null | tr ',' ' ') || etat=""
  quota=$(incus project info "$REMOTE:$PROJECT" -f csv 2>/dev/null) || quota=""
  instances=$(awk -F, '$1=="INSTANCES" {print $3" VM sur "$2}' <<<"$quota")
  cpu=$(awk -F, '$1=="CPU" {print $3"/"$2" vCPU"}' <<<"$quota")
  ram=$(awk -F, '$1=="MEMORY" {print $3"/"$2" de RAM"}' <<<"$quota")
  local ligne
  ligne="════════════════════════════════════════════════════════════════════"
  printf '\n%s\n%s\n%s\n' "${GRAS}$ligne" "  VM Ubuntu sur l'IaaS Phorge · OpenTofu crée, Ansible configure" "$ligne${RAZ}"
  printf '  %s%s\n' "$(pad "Ma VM" 10)" "$VM : ${etat:-pas déployée}"
  printf '  %s%s\n' "$(pad "Réglages" 10)" "$CPU vCPU · $MEMOIRE MiB · $DISQUE GiB · $IMAGE"
  printf '  %s%s\n' "$(pad "Groupe" 10)" "${instances:-?} · ${cpu:-?} · ${ram:-?}"
  printf '%s\n' "────────────────────────────────────────────────────────────────────"
  local entrees=(
    " 1|Vérifier le poste et le quota|./$SELF verifier"
    " 2|Voir ce qui changerait (plan)|./$SELF plan"
    " 3|Déployer / appliquer les réglages|./$SELF deployer"
    " 4|Tester la VM|./$SELF tester"
    " 5|Modifier CPU / RAM / disque|terraform.tfvars, puis plan"
    " 6|État détaillé de la VM|./$SELF etat"
    " 7|Ouvrir un terminal dans la VM|./$SELF shell"
    " 8|Créer un instantané|./$SELF instantane [nom]"
    " 9|Restaurer un instantané|./$SELF restaurer <nom>"
    "10|Redémarrer la VM|./$SELF redemarrer"
    "11|Supprimer la VM|./$SELF supprimer"
    "12|Contrôle qualité du code|./$SELF qualite"
    "13|Garde-fou : agir sur la VM d'un autre|démonstration, ne touche à rien"
    " q|Quitter|"
  )
  local e num libelle commande
  for e in "${entrees[@]}"; do
    IFS='|' read -r num libelle commande <<<"$e"
    printf '  %s) %s%s\n' "$num" "$(pad "$libelle" 38)" "${BLEU}$commande${RAZ}"
  done
}

# Lance une action dans un sous-shell : une erreur ou une annulation ramène au menu au lieu de le fermer.
action() {
  ("$@") || bandeau "$ROUGE" "❌ ÉCHEC : l'action s'est arrêtée (voir le message en rouge ci-dessus)."
  read -r -p "${GRAS}Entrée pour revenir au menu…${RAZ} " _ || true
}

modifier_reglages() {
  local f="$TF_DIR/terraform.tfvars" v
  cp "$f" "$f.avant"
  echo "Entrée seule = garder la valeur actuelle. (Le disque peut grandir, pas rétrécir.)"
  read -r -p "  vCPU (1 à 2)                [$CPU] : " v && [ -n "$v" ] && regler cpu "$v"
  read -r -p "  RAM en MiB (512 à 3072)     [$MEMOIRE] : " v && [ -n "$v" ] && regler memory_mib "$v"
  read -r -p "  Disque en GiB (5 à 30)      [$DISQUE] : " v && [ -n "$v" ] && regler disk_gib "$v"
  # Valeurs vérifiées par OpenTofu (message d'erreur affiché) ; si refusées, on remet le fichier comme avant.
  if (REGLAGES_CHARGES=0; charger_reglages >/dev/null 2>/dev/null) || (REGLAGES_CHARGES=0; charger_reglages >/dev/null); then
    rm -f "$f.avant"
    REGLAGES_CHARGES=0
    charger_reglages 2>/dev/null
    ok "Réglages enregistrés dans $f. Voici ce que « Déployer » appliquerait :"
    cmd_plan -compact-warnings || true
  else
    mv "$f.avant" "$f"
    alerte "Valeur refusée (voir le message ci-dessus) : réglages remis comme avant."
  fi
}

# Démonstration du garde-fou : on choisit une VM du groupe et on « tente » de la redémarrer.
# Ne lance JAMAIS rien : on vérifie seulement si vm.sh l'autoriserait.
demo_garde_fou() {
  local lignes nom proprio choix i=0
  local noms=() proprios=()
  lignes=$(incus list "$REMOTE:" --project "$PROJECT" -f csv -c n,user.owner) || { alerte "Impossible de lister les VM."; return 0; }
  [ -n "$lignes" ] || { echo "Aucune VM dans le groupe."; return 0; }
  info "VM du groupe"
  while IFS=, read -r nom proprio; do
    i=$((i + 1))
    noms+=("$nom")
    proprios+=("${proprio:-${nom#vm-}}")
    printf '  %d) %s   (propriétaire : %s)\n' "$i" "$nom" "${proprio:-?}"
  done <<<"$lignes"
  read -r -p "Sur quelle VM tenter un redémarrage ? (numéro, Entrée = annuler) : " choix
  if ! [[ "$choix" =~ ^[0-9]+$ ]] || [ "$choix" -lt 1 ] || [ "$choix" -gt "$i" ]; then echo "Annulé."; return 0; fi
  nom=${noms[$((choix - 1))]}
  proprio=${proprios[$((choix - 1))]}
  montrer "./$SELF redemarrer -var owner=$proprio"
  if (TF_VARS_ARGS=(-var "owner=$proprio"); REGLAGES_CHARGES=0; charger_reglages >/dev/null 2>&1; vm_geree); then
    ok "$nom est la vôtre : le redémarrage serait autorisé (démonstration : rien n'a été lancé)."
  else
    ok "Garde-fou : commande refusée, $nom n'a pas été touchée."
  fi
}

cmd_menu() {
  [ -t 0 ] || echec "Le menu demande un terminal interactif. Liste des commandes : ./$SELF aide"
  charger_reglages
  local choix nom
  while true; do
    tableau_de_bord
    read -r -p "Choix : " choix || break
    case "$choix" in
      1) action cmd_verifier ;;
      2) action cmd_plan -compact-warnings ;;
      3) action cmd_deployer ;;
      4) action cmd_tester ;;
      5) modifier_reglages; read -r -p "Entrée pour revenir au menu… " _ || true ;;
      6) action cmd_etat ;;
      7) action cmd_shell ;;
      8) read -r -p "Nom de l'instantané (Entrée = nom daté) : " nom; action cmd_instantane ${nom:+"$nom"} ;;
      9) (cmd_lister_instantanes) || true
         read -r -p "Nom de l'instantané à restaurer (Entrée = annuler) : " nom
         [ -n "$nom" ] && action cmd_restaurer "$nom" ;;
      10) action cmd_redemarrer ;;
      11) action cmd_supprimer ;;
      12) action cmd_qualite ;;
      13) action demo_garde_fou ;;
      q | Q) break ;;
      *) ;;
    esac
  done
}

# --- Lecture de la commande et des options ---------------------------------
# Sans argument : le menu dans un terminal, l'aide sinon.
if [ -t 0 ] && [ -t 1 ]; then COMMANDE="${1:-menu}"; else COMMANDE="${1:-aide}"; fi
[ $# -gt 0 ] && shift
OUI=0
TF_VARS_ARGS=() # -var / -var-file : lus par OpenTofu pour toutes les commandes
TOFU_ARGS=()    # transmis tels quels à plan, deployer et supprimer
POS=()          # arguments simples (nom d'instantané)
while [ $# -gt 0 ]; do
  case "$1" in
    --oui) OUI=1 ;;
    -var | -var-file)
      [ $# -ge 2 ] || echec "$1 attend une valeur, ex. : $1 memory_mib=1536"
      TF_VARS_ARGS+=("$1" "$2"); TOFU_ARGS+=("$1" "$2"); shift ;;
    -var=* | -var-file=*) TF_VARS_ARGS+=("$1"); TOFU_ARGS+=("$1") ;;
    -*) TOFU_ARGS+=("$1") ;;
    *) POS+=("$1") ;;
  esac
  shift
done

case "$COMMANDE" in
  plan | deployer | supprimer) "cmd_$COMMANDE" ${TOFU_ARGS[@]+"${TOFU_ARGS[@]}"} ;;
  instantane | restaurer) "cmd_$COMMANDE" ${POS[@]+"${POS[@]}"} ;;
  lister-instantanes) cmd_lister_instantanes ;;
  menu | verifier | configurer | tester | etat | redemarrer | shell | qualite) "cmd_$COMMANDE" ;;
  aide | -h | --help) aide ;;
  *) aide; echec "Commande inconnue : $COMMANDE" ;;
esac
