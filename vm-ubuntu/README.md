# VM Ubuntu sur l'IaaS Phorge : OpenTofu + Ansible

**Consigne :** déployer une VM Ubuntu (1 Go de RAM, 1 cœur), et savoir la déployer, la modifier, annuler un changement et la supprimer, avec la documentation.

**Statut :** ✅ testé de bout en bout le 14/12/2026 par Martial Laubier : déployée, vérifiée, modifiée, annulée, supprimée. Détail et résultats : [RAPPORT-TEST.md](RAPPORT-TEST.md).

Le code est commun à tout le groupe. Chacun déploie **sa** VM (`vm-<prénom>`) avec ses propres réglages, sans toucher à celles des autres.

---

## Démarrer en 5 minutes

```bash
cd vm-ubuntu
cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # puis y mettre son prénom : owner = "prenom"
./vm.sh verifier     # outils, connexion, place libre dans le quota
./vm.sh deployer     # montre le plan, demande confirmation, crée la VM puis la configure
./vm.sh tester       # vérifie que la VM respecte la consigne
./vm.sh supprimer    # libère la place pour le groupe
```

Sous Windows, voir [Sans le script](#sans-le-script-windows-ou-pour-comprendre).

---

## Comment ça marche

```
 Mon poste                                IaaS Phorge (cluster Incus, 3 serveurs)
┌───────────────────────┐   HTTPS :443   ┌──────────────────────────────────────────┐
│ OpenTofu (terraform/) │ ─────────────▶ │ projet groupe5                           │
│  crée / modifie /     │   API Incus    │  ┌───────────────────────────────┐       │
│  supprime la VM       │   connexion    │  │ vm-<prénom>  Ubuntu 24.04     │       │
│        │ écrit        │   SSO          │  │ 1 vCPU · 1 GiB · disque 10 GiB│       │
│        ▼              │                │  │ réseau « net » (OVN, privé)   │       │
│ inventaire Ansible    │                │  │ disque sur « remote » (Ceph)  │       │
│        │              │  incus exec    │  └───────────────────────────────┘       │
│ Ansible (ansible/)    │ ─────────────▶ │  configuration : mises à jour, paquets,  │
│  configure la VM      │   (pas de SSH) │  fuseau horaire, mises à jour auto       │
└───────────────────────┘                └──────────────────────────────────────────┘
```

1. **OpenTofu** (le Terraform libre) décrit la VM dans des fichiers `.tf`. Il garde en mémoire ce qu'il a créé (le fichier d'état `terraform.tfstate`). Il sait donc créer, modifier ou supprimer **exactement** cette VM.
2. Au premier démarrage, **cloud-init** règle le minimum (fuseau horaire, SSH sans mot de passe).
3. OpenTofu écrit l'**inventaire Ansible** (`ansible/inventory/hosts.yml`) avec le nom et la taille de la VM.
4. **Ansible** configure la VM en passant par l'API Incus, comme `incus exec`. Il n'y a ni clé SSH ni IP publique à gérer, alors que la VM est sur un réseau privé.
5. Les **tests** (`verify.yml`) comparent la VM réelle à ce qui a été demandé.

---

## Prérequis (une seule fois)

### 1. Les outils

| Outil | Mac | Linux / WSL | Windows |
|---|---|---|---|
| OpenTofu | `brew install opentofu` | https://opentofu.org/docs/intro/install/ | `winget install --exact --id=OpenTofu.Tofu` |
| Incus (client) | `brew install incus` | paquet `incus-client` | `winget install LinuxContainers.Incus` |
| Ansible | `brew install ansible` | `sudo apt install ansible` | dans WSL (Ansible ne tourne pas sous Windows) |

Optionnels, pour `./vm.sh qualite` : `ansible-lint`, `yamllint`, `shellcheck`.

### 2. Brancher la CLI Incus sur l'IaaS

```bash
incus remote add phorge https://iaas.phorge.fr:443 --auth-type=oidc --project groupe5
incus remote switch phorge
incus list          # doit répondre, même vide
```

- Le `:443` est **obligatoire** : sans lui, la CLI essaie le port 8443, qui ne répond pas.
- La commande affiche un lien `https://auth.phorge.fr/device?code=…` : l'ouvrir et se connecter avec son compte Phorge.
- OpenTofu et Ansible réutilisent cette connexion : il n'y a aucun mot de passe à mettre dans le code.

### 3. Ses réglages personnels

```bash
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

Puis, dans `terraform/terraform.tfvars`, mettre son prénom en minuscules : `owner = "prenom"`.
Ce fichier n'est **pas** envoyé sur git : chacun a le sien.

---

## Cycle de vie de la VM

| Je veux… | Commande | Ce qui se passe |
|---|---|---|
| savoir si je peux déployer | `./vm.sh verifier` | outils, connexion, quota et VM du groupe ; ne change rien |
| voir avant de faire | `./vm.sh plan` | liste ce qui serait créé, modifié ou supprimé ; ne change rien |
| **déployer** | `./vm.sh deployer` | plan, confirmation, création, configuration Ansible |
| **vérifier** | `./vm.sh tester` | tests de conformité, puis contrôle qu'un 2ᵉ passage d'Ansible ne change rien |
| **modifier** | changer une valeur dans `terraform.tfvars`, puis `./vm.sh deployer` | le plan montre la différence (`~ update in-place`) avant de l'appliquer. Une **hausse** de RAM ou de CPU s'applique à chaud ; une **baisse** seulement après `./vm.sh redemarrer` |
| **annuler** avant d'appliquer | répondre `N` à la confirmation | rien n'est changé |
| **annuler** une modification | remettre l'ancienne valeur, puis `./vm.sh deployer` | OpenTofu remet la VM comme avant |
| **revenir en arrière** dans la VM | `./vm.sh instantane avant-test`, puis `./vm.sh restaurer avant-test` | photo du disque, puis retour à cette photo |
| **supprimer** | `./vm.sh supprimer` | supprime **ma** VM (et rien d'autre), puis affiche le quota libéré |
| redémarrer | `./vm.sh redemarrer` | redémarre et attend que la VM réponde |
| entrer dans la VM | `./vm.sh shell` | terminal root dans la VM |
| voir son état | `./vm.sh etat` | état, IP, CPU, RAM |

Options : `--oui` saute les confirmations. Les options OpenTofu passent telles quelles, par exemple `./vm.sh plan -var memory=1536MiB` pour essayer une valeur sans modifier son fichier.

### Exemple : modifier puis annuler

```bash
# terraform.tfvars : memory = "1536MiB"
./vm.sh deployer     # plan : ~ "limits.memory" = "1GiB" -> "1536MiB"
./vm.sh tester       # la VM voit bien ~1,5 GiB
# terraform.tfvars : retirer la ligne (retour à 1GiB)
./vm.sh deployer     # plan : ~ "limits.memory" = "1536MiB" -> "1GiB"
./vm.sh redemarrer   # une baisse de RAM ne s'applique qu'au redémarrage
./vm.sh tester       # la VM a bien de nouveau 1 GiB
```

Ce scénario a été joué en vrai : voir [RAPPORT-TEST.md](RAPPORT-TEST.md), étapes 5 et 6.

---

## Réglages (variables)

Tous dans `terraform/terraform.tfvars`. Seul `owner` est obligatoire.

| Variable | Défaut | Rôle | Garde-fou |
|---|---|---|---|
| `owner` | (obligatoire) | prénom : la VM s'appelle `vm-<owner>` | minuscules, chiffres, tirets |
| `cpu` | `1` | vCPU | entre 1 et 2 (quota) |
| `memory` | `"1GiB"` | RAM | au plus `3GiB` (quota) |
| `disk_size` | `"10GiB"` | disque système | en GiB |
| `image` | `"images:ubuntu/noble/cloud"` | Ubuntu 24.04 LTS avec cloud-init | |
| `timezone` | `"Europe/Paris"` | fuseau horaire | |
| `incus_remote` | `"phorge"` | nom du serveur dans `incus remote list` | |
| `incus_project` | `"groupe5"` | projet du groupe | |
| `storage_pool` | `"remote"` | stockage (Ceph) | |

Une valeur interdite est refusée **avant** de toucher au serveur (`validation` dans `variables.tf`). Côté Ansible, les valeurs du rôle sont dans `ansible/roles/base/defaults/main.yml` (paquets, redémarrage automatique).

---

## Quota du groupe : à respecter

Quota partagé par les 5 membres (`incus project info groupe5`) :

| Instances | VM | Conteneurs | CPU | RAM | Disque |
|---|---|---|---|---|---|
| 2 | 2 | **0** | 2 vCPU | 3 GiB | 65 GiB |

- Avec la consigne (1 vCPU et 1 GiB par VM), le groupe ne peut avoir que **2 VM en même temps**.
- Une VM **arrêtée compte quand même** : il faut la **supprimer** pour rendre la place.
- `./vm.sh deployer` refuse de créer une VM si le quota est plein, et affiche à qui sont les VM existantes.
- Chacun ne supprime que **sa** VM : `./vm.sh supprimer` ne touche qu'aux ressources de son propre fichier d'état.

---

## Sans le script (Windows, ou pour comprendre)

`vm.sh` ne fait qu'enchaîner ces commandes :

```bash
# Sur Mac uniquement (vm.sh le fait tout seul) : dire au provider où est la configuration de la CLI incus
export INCUS_CONF="$HOME/Library/Application Support/incus"
# Sous Windows (PowerShell) : $env:INCUS_CONF = "$env:APPDATA\incus"

# Déployer / modifier
cd terraform
tofu init                              # 1re fois : télécharge les providers
tofu plan -out=vm.tfplan               # montre ce qui va changer
tofu apply vm.tfplan                   # applique exactement ce plan
cd ../ansible
ansible-playbook site.yml              # configure la VM
ansible-playbook verify.yml            # vérifie la VM

# Supprimer
cd ../terraform
tofu destroy
```

Sous Windows : OpenTofu et Incus en PowerShell, Ansible dans WSL.

---

## Arborescence

```
vm-ubuntu/
├── README.md                    ce document
├── RAPPORT-TEST.md              test réel de bout en bout (commandes et résultats)
├── vm.sh                        point d'entrée unique (Mac, Linux, WSL)
├── terraform/                   OpenTofu : CE QUI existe
│   ├── versions.tf              versions d'OpenTofu et des providers
│   ├── providers.tf             connexion à l'IaaS (réutilise la CLI incus)
│   ├── variables.tf             réglages et garde-fous
│   ├── main.tf                  la VM + l'inventaire Ansible généré
│   ├── outputs.tf               nom, IP, ressources, commande d'accès
│   ├── terraform.tfvars.example modèle des réglages personnels
│   ├── templates/               cloud-init et inventaire
│   ├── tests/                   tests hors ligne (tofu test)
│   └── .terraform.lock.hcl      versions exactes des providers (à versionner)
└── ansible/                     Ansible : COMMENT c'est configuré
    ├── ansible.cfg
    ├── requirements.yml         collection community.general
    ├── site.yml                 configuration
    ├── verify.yml               tests de la VM
    ├── .yamllint
    ├── inventory/hosts.yml      généré par OpenTofu (pas versionné)
    └── roles/base/              rôle socle : mises à jour, paquets, fuseau, mises à jour auto
```

Fichiers volontairement absents de git (`.gitignore`) : `terraform.tfvars` (réglages perso), `*.tfstate` (état propre à chacun), `.terraform/`, l'inventaire généré.

---

## Qualité du code

```bash
./vm.sh qualite
```

Ne touche pas au serveur. Contrôle :

- OpenTofu : `tofu fmt` (format), `tofu validate`, et `tofu test`, 4 tests hors ligne qui vérifient la consigne et les refus en cas de dépassement du quota ;
- Ansible : syntaxe des playbooks, `ansible-lint` (profil le plus strict, « production »), `yamllint` ;
- `shellcheck` sur `vm.sh`.

---

## Dépannage

| Message | Cause | Solution |
|---|---|---|
| `dial tcp …:8443: i/o timeout` | remote créé sans `:443` | `incus remote remove phorge`, puis le recréer avec `https://iaas.phorge.fr:443` |
| `Incus socket with write permissions not found` | le provider ne trouve pas la configuration de la CLI incus (Mac, Windows) | passer par `./vm.sh`, ou définir `INCUS_CONF` (voir [Sans le script](#sans-le-script-windows-ou-pour-comprendre)) |
| `UNREACHABLE` juste après un redémarrage | l'agent Incus de la VM n'est pas encore prêt | patienter quelques secondes ; `redemarrer` et `restaurer` attendent déjà l'agent |
| test RAM : « 1536 MiB donnés à la VM au lieu de 1024 » après une baisse | une baisse de RAM ne s'applique qu'au redémarrage | `./vm.sh redemarrer` |
| lien `auth.phorge.fr/device?code=…` | session SSO expirée | ouvrir le lien et se connecter |
| `Le groupe a déjà 2 VM sur 2` | quota plein | attendre qu'une VM soit supprimée (le message dit à qui elles sont) |
| `terraform.tfvars absent` | réglages personnels non créés | `cp terraform/terraform.tfvars.example terraform/terraform.tfvars`, puis mettre son prénom |
| `Instance "vm-x" already exists` | une VM de ce nom existe hors d'OpenTofu (créée à la main) | la supprimer à la main (`incus delete vm-x --force`) si c'est la sienne, ou choisir un autre `owner` |
| ansible-lint : `couldn't resolve module community.general…` | ansible-lint installé à part | passer par `./vm.sh qualite`, qui lui indique les collections d'Ansible |

---

## Pourquoi ces choix

| Choix | Raison |
|---|---|
| OpenTofu plutôt que des commandes `incus` à la main | déclaratif : on décrit le résultat voulu, l'outil calcule quoi faire. Le plan montre tout avant d'agir, et l'état permet de modifier ou supprimer exactement ce qui a été créé |
| Ansible via l'API Incus (connexion `community.general.incus`) | la VM est sur un réseau privé, sans IP publique : pas de SSH, pas de clé, pas de bastion |
| cloud-init réduit au minimum | toute la configuration est dans Ansible, relançable et testable ; cloud-init ne sert qu'au premier démarrage |
| Inventaire généré par OpenTofu | une seule source de vérité : le nom et la taille sont écrits une seule fois, dans les `.tf` |
| `plan -out` puis `apply` de ce plan | on applique exactement ce qu'on a relu |
| Disque de 10 GiB au lieu de 30 | ménage le quota disque du groupe (65 GiB au total) |
| État local, propre à chacun | chacun gère sa VM ; un état partagé (backend distant) serait utile si on gérait des ressources communes |
| Tests (`tofu test`, `verify.yml`, idempotence) | prouver que la VM respecte la consigne, et qu'on peut relancer sans risque |
