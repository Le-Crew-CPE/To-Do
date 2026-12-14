# VM Ubuntu sur l'IaaS Phorge : OpenTofu + Ansible

**Consigne :** déployer une VM Ubuntu (1 vCPU, 1 GiB de RAM), savoir la déployer, la modifier, annuler un changement et la supprimer, avec la documentation.

**Statut :** ✅ cycle complet testé en vrai **sur macOS** le 14/12/2026 par Martial Laubier : déployée, vérifiée, modifiée, remise à l'état initial, restaurée, supprimée. Détail : [RAPPORT-TEST.md](RAPPORT-TEST.md). Linux et Windows (WSL) : pas encore testés.

Le code est commun au groupe. Chacun déploie **sa** VM (`vm-<prénom>`) avec ses propres réglages, sans toucher à celles des autres.

> **Règles du groupe**, à lire avant tout :
> - **2 VM à la fois pour nous 5.** Le quota ne permet que 2 VM dans le groupe, allumées ou éteintes. Prévenir le groupe avant de déployer, puis `./vm.sh supprimer` le jour même, dès que `tester` est passé.
> - Pour l'exercice « modifier », changer la **RAM** (1024 → 1536), pas le CPU : le CPU du groupe est déjà au maximum avec 2 VM.
> - **Ne pas perdre `terraform/terraform.tfstate`.** C'est le seul lien entre OpenTofu et votre VM : sans lui, `supprimer` ne peut plus la supprimer.

---

## Démarrage rapide

Première fois ? Faire d'abord l'[Installation](#installation-une-seule-fois).

```bash
cd vm-ubuntu
cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # puis remplacer prenom par son prénom, ex. owner = "elodie"
./vm.sh                # tableau de bord : état de sa VM, réglages, quota du groupe, et toutes les actions
```

Ou commande par commande :

```bash
./vm.sh verifier       # outils, connexion, place libre dans le quota (ne change rien)
./vm.sh deployer       # montre le plan, demande confirmation, crée la VM puis la configure (~5 min la 1re fois)
./vm.sh tester         # vérifie que la VM respecte la consigne
./vm.sh supprimer      # rend la place au groupe
```

Chaque commande affiche **en bleu la vraie commande** OpenTofu, Ansible ou Incus qu'elle lance (`$ tofu -chdir=terraform plan …`). On voit ce qui se passe, et on peut le refaire à la main.

---

## Comment ça marche

```
 Mon poste                                  IaaS Phorge (cluster Incus, 3 serveurs)
+-------------------------+  HTTPS :443   +-------------------------------------------+
| OpenTofu (terraform/)   | -------------> | projet groupe5                            |
|  crée / modifie /       |   API Incus,   |   +-----------------------------------+   |
|  supprime la VM         |   connexion    |   | vm-<prénom>   Ubuntu 24.04        |   |
|        | écrit          |   SSO          |   | 1 vCPU · 1 GiB · disque 10 GiB    |   |
|        v                |                |   | réseau privé du groupe            |   |
| inventaire Ansible      |                |   +-----------------------------------+   |
|        |                |  incus exec    |                                           |
| Ansible (ansible/)      | -------------> |  configuration : paquets, fuseau horaire, |
|  configure, puis teste  |  (pas de SSH)  |  mises à jour de sécurité automatiques    |
+-------------------------+                +-------------------------------------------+
```

1. **OpenTofu** décrit la VM dans des fichiers `.tf` (*déclaratif* : on décrit le résultat voulu, l'outil calcule quoi faire). Il garde en mémoire ce qu'il a créé dans son **état**. Il sait donc créer, modifier ou supprimer **exactement** cette VM.
2. OpenTofu écrit l'**inventaire Ansible** (`ansible/inventory/hosts.yml`) avec le nom et la taille attendus de la VM.
3. **Ansible** configure la VM en passant par l'API Incus, comme `incus exec`. Il n'y a ni clé SSH ni IP publique à gérer, même si la VM n'a qu'une adresse privée.
4. Les **tests** (`verify.yml`) comparent la VM réelle à ce qui a été demandé.

**Vocabulaire**

| Terme | Sens |
|---|---|
| provider | extension d'OpenTofu qui sait parler à une API (ici `lxc/incus`) |
| état (`terraform.tfstate`) | la mémoire d'OpenTofu : ce qu'il a créé |
| plan | ce qu'OpenTofu va faire : `+` créer, `~` modifier, `-` supprimer |
| remote | un serveur Incus connu de la CLI (ici `phorge`) |
| agent Incus | service dans la VM qui permet `incus exec`, et donc Ansible |
| collection | paquet de plugins Ansible (ici `community.general`, pour la connexion `incus`) |
| rôle | configuration Ansible réutilisable (ici `base`) |
| idempotent | relancer ne change rien si tout est déjà en place |
| à chaud | sans redémarrer la VM |
| instantané | point de retour : disque et configuration de la VM à un instant |

---

## Installation (une seule fois)

### 1. Les outils

**Mac**

```bash
brew install opentofu incus ansible
```

**Linux (Ubuntu 24.04 ou plus récent)**, non testé

```bash
sudo apt update && sudo apt install -y git pipx
pipx install --include-deps ansible           # Ansible récent (celui d'apt est trop ancien)
# OpenTofu : https://opentofu.org/docs/intro/install/deb/
# Client Incus 6 ou plus : https://github.com/zabbly/incus (le paquet incus-client d'Ubuntu 24.04 est trop ancien)
```

**Windows : tout se fait dans WSL**, non testé

Ansible ne tourne pas sous Windows. Et sa connexion `incus` lance la commande `incus` sur la machine où tourne Ansible. On installe donc **tout** dans WSL, pas avec winget :

```powershell
wsl --install -d Ubuntu-24.04      # une seule fois, puis ouvrir « Ubuntu »
```

Ensuite, dans le terminal Ubuntu, suivre la partie **Linux** ci-dessus. Cloner le dépôt **dans `~`**, jamais dans `/mnt/c/…` : là, Ansible ignore sa configuration et les fins de ligne Windows cassent `vm.sh`.

```bash
cd ~ && git clone git@github.com:Le-Crew-CPE/To-Do.git
```

Optionnels, pour `./vm.sh qualite` : `ansible-lint`, `yamllint`, `shellcheck`.
La collection Ansible `community.general` (version figée) est installée automatiquement dans `ansible/collections/` au premier lancement de `vm.sh`.

### 2. Brancher la CLI Incus sur l'IaaS (dans le même terminal que le reste)

```bash
incus remote add phorge https://iaas.phorge.fr:443 --auth-type=oidc --project groupe5
incus remote switch phorge
incus list          # doit répondre, même vide
```

- Le `:443` est **obligatoire** : sans lui, la CLI essaie le port 8443, qui ne répond pas.
- La commande affiche un lien `https://auth.phorge.fr/device?code=…` : l'ouvrir dans le navigateur et se connecter avec son compte Phorge.
- OpenTofu et Ansible réutilisent cette connexion : il n'y a aucun mot de passe dans le code.

### 3. Ses réglages personnels

```bash
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

Dans `terraform/terraform.tfvars`, remplacer `prenom` par son prénom, en minuscules sans accent : `owner = "elodie"`. Deux personnes avec le même prénom : `thomas-b`.
Ce fichier n'est **pas** versionné (il est dans `.gitignore`) : chacun a le sien.

---

## Utilisation

### Le tableau de bord : `./vm.sh`

```
════════════════════════════════════════════════════════════════════
  VM Ubuntu sur l'IaaS Phorge · OpenTofu crée, Ansible configure
════════════════════════════════════════════════════════════════════
  Ma VM     vm-elodie : RUNNING 10.217.67.3 (enp5s0)
  Réglages  1 vCPU · 1024 MiB · 10 GiB · images:ubuntu/noble/cloud
  Groupe    1 VM sur 2 · 1/2 vCPU · 1.00GiB/3.00GiB de RAM
────────────────────────────────────────────────────────────────────
   1) Vérifier le poste et le quota         ./vm.sh verifier
   2) Voir ce qui changerait (plan)         ./vm.sh plan
   3) Déployer / appliquer les réglages     ./vm.sh deployer
   4) Tester la VM                          ./vm.sh tester
   5) Modifier CPU / RAM / disque           terraform.tfvars, puis plan
   …
  11) Supprimer la VM                       ./vm.sh supprimer
  12) Contrôle qualité du code              ./vm.sh qualite
```

« Modifier » demande les nouvelles valeurs et les écrit dans `terraform.tfvars`. Une valeur interdite est refusée, et le fichier est remis comme avant. Le menu montre ensuite le plan.

### Toutes les commandes

| Je veux… | Commande | Ce qui se passe |
|---|---|---|
| le tableau de bord | `./vm.sh` | menu interactif |
| voir toutes les commandes | `./vm.sh aide` | affiche l'aide |
| savoir si je peux déployer | `./vm.sh verifier` | outils, collection, connexion, quota et VM du groupe ; ne change rien |
| voir avant de faire | `./vm.sh plan` | ce qui serait créé, modifié ou supprimé ; ne change rien |
| **déployer** | `./vm.sh deployer` | plan, confirmation, création, configuration Ansible (avec mise à jour complète des paquets à la création) |
| **vérifier** | `./vm.sh tester` | 7 vérifications de conformité, puis 2 passages d'Ansible : le 2ᵉ doit donner `changed=0` |
| **modifier** | changer une valeur dans `terraform.tfvars` (ou menu 5), puis `./vm.sh deployer` | le plan montre la différence (`~ update in-place`) avant de l'appliquer. Une **hausse** de RAM s'applique à chaud ; une **baisse** seulement après `./vm.sh redemarrer` |
| **annuler** avant d'appliquer | répondre `N` à la confirmation | rien n'est changé |
| **annuler** une modification | remettre l'ancienne valeur, puis `./vm.sh deployer` | OpenTofu remet la VM comme avant |
| **revenir en arrière** dans la VM | `./vm.sh instantane avant-test`, puis `./vm.sh restaurer avant-test` | retour à l'état du disque et de la configuration |
| lister mes instantanés | `./vm.sh lister-instantanes` | noms et dates |
| relancer seulement Ansible | `./vm.sh configurer` | rejoue la configuration, par exemple après un échec ; la VM n'est pas recréée |
| redémarrer | `./vm.sh redemarrer` | redémarre et attend que la VM réponde |
| entrer dans la VM | `./vm.sh shell` | terminal root (`exit` pour sortir) |
| voir son état | `./vm.sh etat` | état, IP, CPU, RAM |
| **supprimer** | `./vm.sh supprimer` | supprime **ma** VM, et rien d'autre, puis affiche le quota libéré |
| contrôler le code | `./vm.sh qualite` | format, validation, tests, lint ; ne touche pas au serveur |

Options :
- `--oui` saute les confirmations.
- `-var nom=valeur` remplace un réglage le temps d'une commande, par exemple `./vm.sh plan -var memory_mib=1536`.

Garde-fou : `redemarrer`, `shell`, `instantane`, `restaurer` et `lister-instantanes` ne visent **que** la VM présente dans votre état OpenTofu. Même avec un prénom en double, on ne peut pas toucher la VM d'un autre.

### Exemple : modifier puis annuler

```bash
# terraform.tfvars : ajouter  memory_mib = 1536
./vm.sh deployer     # plan : ~ "limits.memory" = "1024MiB" -> "1536MiB", appliqué à chaud
./vm.sh tester       # la VM a bien 1536 MiB
# terraform.tfvars : retirer la ligne (retour à 1024)
./vm.sh deployer     # plan : ~ "limits.memory" = "1536MiB" -> "1024MiB"
./vm.sh redemarrer   # une baisse de RAM ne s'applique qu'au redémarrage
./vm.sh tester       # la VM a bien de nouveau 1024 MiB
```

Ce scénario a été joué en vrai : voir [RAPPORT-TEST.md](RAPPORT-TEST.md).

---

## Réglages (variables)

Tous dans `terraform/terraform.tfvars`. Seul `owner` est obligatoire.

| Variable | Défaut | Rôle | Garde-fou |
|---|---|---|---|
| `owner` | (obligatoire) | prénom : la VM s'appelle `vm-<owner>` | minuscules sans accent, chiffres, tirets ; 2 à 21 caractères ; commence par une lettre, ne finit pas par un tiret ; pas `prenom` |
| `cpu` | `1` | vCPU | 1 ou 2 |
| `memory_mib` | `1024` | RAM en MiB | multiple de 128, de 512 à 3072 |
| `disk_gib` | `10` | disque système en GiB | de 5 à 30 (peut grandir, pas rétrécir) |
| `image` | `"images:ubuntu/noble/cloud"` | Ubuntu 24.04 LTS avec cloud-init | une image Ubuntu |
| `timezone` | `"Europe/Paris"` | fuseau horaire réglé par Ansible | |
| `incus_remote` | `"phorge"` | nom du serveur dans `incus remote list` | |
| `incus_project` | `"groupe5"` | projet du groupe | |
| `storage_pool` | `"remote"` | stockage partagé du cluster | |

Une valeur interdite est refusée **avant** de toucher au serveur (blocs `validation` de `variables.tf`). Le quota est **partagé** : si une autre VM tourne déjà, il ne reste qu'1 vCPU et 2 GiB pour la vôtre, et le serveur refusera davantage.
Côté Ansible, les réglages du rôle sont dans `ansible/roles/base/defaults/main.yml` : paquets, mise à jour complète, redémarrage automatique.

---

## Quota du groupe

Quota partagé par les 5 membres (`incus project info groupe5`) :

| Instances | VM | Conteneurs | CPU | RAM | Disque |
|---|---|---|---|---|---|
| 2 | 2 | **0** | 2 vCPU | 3 GiB | 65 GiB |

- `./vm.sh deployer` refuse de créer une VM si le quota est plein, et affiche à qui sont les VM existantes.
- `./vm.sh supprimer` ne supprime que les ressources de **votre** état OpenTofu.
- L'image Ubuntu reste en cache dans le projet (environ 330 MiB de disque). Incus l'efface seul après quelques jours sans usage.

---

## Dépannage

| Message | Cause | Solution |
|---|---|---|
| `dial tcp …:8443: i/o timeout` | remote créé sans `:443` | `incus remote remove phorge`, puis le recréer avec `https://iaas.phorge.fr:443` |
| lien `auth.phorge.fr/device?code=…` | session SSO expirée | ouvrir le lien et se connecter ; `vm.sh` l'affiche dès le début de chaque commande |
| `IaaS injoignable ou session refusée` | réseau, ou connexion refusée | `incus list phorge:` pour voir l'erreur exacte |
| `Le groupe a déjà 2 VM sur 2` | quota plein | attendre qu'une VM soit supprimée (le message dit à qui elles sont) |
| `Réglages absents` / `Réglage refusé` | `terraform.tfvars` manquant ou valeur interdite | voir [Réglages](#réglages-variables) ; le message d'OpenTofu dit quelle valeur et pourquoi |
| `vm-x existe déjà sur l'IaaS mais pas dans l'état OpenTofu` | nouveau clone, autre PC, état perdu, ou VM créée à la main | si c'est la vôtre, la reprendre avec la commande `tofu import` affichée ; sinon, choisir un autre `owner` |
| `n'est pas gérée par ce dossier` | la VM visée n'est pas dans votre état | garde-fou normal : on ne touche pas la VM d'un autre |
| `Incus socket with write permissions not found` | le provider ne trouve pas la configuration de la CLI incus | passer par `./vm.sh` (Mac), ou `export INCUS_CONF=…` (voir [Sans le script](#sans-le-script-pour-comprendre)) |
| `incus: command not found` ou `The remote "phorge" doesn't exist` pendant Ansible | pas de CLI incus, ou pas de remote, là où tourne Ansible | installer `incus` et refaire `incus remote add` dans **le même** terminal (WSL sous Windows) |
| `Aucune VM dans l'inventaire` | pas encore déployé, ou dépôt sous `/mnt/c` (WSL) | `./vm.sh deployer` ; sous WSL, cloner dans `~` |
| `/usr/bin/env: 'bash\r'` | fins de ligne Windows | cloner depuis WSL, pas depuis Windows |
| `deployer` échoue pendant Ansible | la VM est créée, seule la configuration a échoué | corriger, puis `./vm.sh configurer` ; ou `./vm.sh supprimer` pour rendre la place |
| `UNREACHABLE` juste après un redémarrage | l'agent Incus de la VM n'est pas encore prêt | patienter ; `redemarrer` et `restaurer` attendent déjà l'agent |
| test RAM : « 1536 MiB donnés à la VM au lieu de 1024 » | une baisse de RAM ne s'applique qu'au redémarrage | `./vm.sh redemarrer` |
| refus du serveur sur `limits.cpu` ou `limits.memory` | quota partagé dépassé avec l'autre VM | revenir à 1 vCPU et 1024 MiB |

---

## Sans le script (pour comprendre)

`vm.sh` enchaîne ces commandes **et ajoute des contrôles** que l'on perd ici : quota, réglages, confirmation, VM d'un autre, attente de l'agent, idempotence. Tout se lance dans le même terminal (Mac, Linux ou WSL).

```bash
# Sur Mac uniquement (vm.sh le fait tout seul) : où le provider trouve la configuration de la CLI incus
export INCUS_CONF="$HOME/Library/Application Support/incus"

# Déployer / modifier
incus list phorge: --project groupe5                     # place libre ? (2 VM au plus)
cd terraform
tofu init                                                # 1re fois : télécharge les providers
tofu plan -out=vm.tfplan                                 # montre ce qui va changer
tofu apply vm.tfplan                                     # applique exactement ce plan
cd ../ansible
ansible-galaxy collection install -r requirements.yml -p collections   # 1re fois
ansible-playbook -i inventory/hosts.yml site.yml -e base_upgrade=true  # configure (mise à jour complète à la création)
ansible-playbook -i inventory/hosts.yml verify.yml                     # vérifie

# Supprimer
cd ../terraform
tofu destroy                                             # répondre yes
```

---

## Pourquoi ces choix

| Choix | Raison |
|---|---|
| OpenTofu plutôt que des commandes `incus` à la main | déclaratif : on décrit le résultat voulu. Le plan montre tout avant d'agir, et l'état permet de modifier ou supprimer exactement ce qui a été créé |
| OpenTofu plutôt que Terraform | même langage et mêmes fichiers, mais licence libre (MPL 2.0) ; Terraform est passé sous licence BUSL en 2023. Le code reste compatible Terraform ≥ 1.8 (sans `vm.sh`, qui appelle `tofu`) |
| Ansible via l'API Incus (connexion `community.general.incus`) | la VM n'a qu'une adresse privée : pas de SSH, de clé ni de bastion |
| Inventaire généré par OpenTofu | une seule source de vérité : nom et taille ne sont écrits qu'une fois, dans les `.tf` |
| `plan -out`, puis `apply` de ce plan | on applique exactement ce qu'on a relu |
| Mise à jour complète des paquets seulement à la création | un 2ᵉ passage d'Ansible reste sans changement (idempotence). Les mises à jour de sécurité sont ensuite automatiques chaque jour |
| Versions figées (`.terraform.lock.hcl`, collection en version exacte) | même résultat sur tous les postes |
| Disque de 10 GiB au lieu de 30 | ménage le quota disque du groupe (65 GiB au total) |
| État local, propre à chacun | chacun gère sa VM. Un état partagé (backend distant) servirait pour des ressources communes |
| Tests à 3 niveaux (`tofu test`, `verify.yml`, idempotence) et lint strict | prouver que la VM respecte la consigne, et qu'on peut relancer sans risque |

**Limites connues**
- Testé seulement sur macOS ; Linux et WSL suivent la même logique, mais n'ont pas été joués.
- État OpenTofu local : il faut le garder sur sa machine (pas de backend partagé).
- Ansible a besoin de la CLI `incus` sur sa machine : pas de Windows natif, seulement WSL.
- Pas d'intégration continue : `./vm.sh qualite` se lance à la main.

---

## Arborescence

```
vm-ubuntu/
├── README.md                     ce document
├── RAPPORT-TEST.md               test réel de bout en bout (commandes et résultats)
├── vm.sh                         point d'entrée unique : menu et commandes (Mac, Linux, WSL)
├── .gitignore / .gitattributes   fichiers perso exclus ; fins de ligne Unix
├── terraform/                    OpenTofu : CE QUI existe
│   ├── versions.tf               versions d'OpenTofu et des providers
│   ├── providers.tf              connexion à l'IaaS (réutilise la CLI incus)
│   ├── variables.tf              réglages et garde-fous
│   ├── main.tf                   la VM + l'inventaire Ansible généré
│   ├── outputs.tf                nom, IP, ressources, commande d'accès
│   ├── terraform.tfvars.example  modèle des réglages personnels
│   ├── tests/                    9 tests hors ligne (tofu test)
│   └── .terraform.lock.hcl       versions exactes des providers (Mac, Linux, Windows)
└── ansible/                      Ansible : COMMENT c'est configuré
    ├── ansible.cfg
    ├── requirements.yml          collection community.general (version figée)
    ├── check-inventory.yml       garde-fou : refuse un inventaire vide
    ├── site.yml                  configuration
    ├── verify.yml                vérifications de la VM
    ├── .ansible-lint / .yamllint
    ├── inventory/hosts.yml       généré par OpenTofu (pas versionné)
    └── roles/base/               rôle socle : paquets, fuseau horaire, mises à jour auto (+ ses tests)
```

Fichiers volontairement absents de git (`.gitignore`) : `terraform.tfvars` (réglages perso), `*.tfstate` (état propre à chacun), `.terraform/`, l'inventaire généré, `ansible/collections/`.

---

## Qualité du code

```bash
./vm.sh qualite
```

Ne touche pas au serveur, et échoue si un seul contrôle échoue :
- OpenTofu : `tofu fmt`, `tofu validate`, et `tofu test` (9 tests hors ligne : consigne, inventaire, refus des valeurs interdites) ;
- Ansible : syntaxe, `ansible-lint` au profil le plus strict (« production »), `yamllint` ;
- `shellcheck` sur `vm.sh`.
