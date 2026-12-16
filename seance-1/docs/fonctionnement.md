# Comment ça fonctionne

[← Retour au README](../README.md)

## L'idée

On décrit dans des fichiers **ce que l'on veut** (« une VM Ubuntu, 1 vCPU, 1 GiB »).
- **OpenTofu** la crée sur le cloud.
- **Ansible** configure ce qu'il y a dedans.
- **Des tests** vérifient que le résultat correspond à la demande.

C'est l'*Infrastructure as Code* : l'infrastructure se gère comme du code. Elle est versionnée, relue et testée, et on peut la refaire à l'identique.

## Ce qui se passe, étape par étape

| # | Commande | Ce qui se passe |
|---|---|---|
| 1 | `tofu apply` | OpenTofu lit les `.tf` et vos réglages (`terraform.tfvars`). Les **validations** refusent une valeur interdite avant de contacter le serveur. |
| 2 | (plan) | OpenTofu compare **ce que décrit le code** avec **ce qui existe**. Il annonce ce qu'il va faire : `+` créer, `~` modifier, `-` supprimer. Il attend `yes`. |
| 3 | (apply) | OpenTofu envoie les ordres à l'**API Incus**. Le cloud crée la VM depuis l'image Ubuntu. Au premier démarrage, **cloud-init** prépare le système. |
| 4 | (fin) | OpenTofu note ce qu'il a créé dans son **état** (`terraform.tfstate`), puis écrit l'**inventaire Ansible** (`ansible/inventory/hosts.yml`) : le nom de la VM et les valeurs attendues. |
| 5 | `ansible-playbook site.yml` | Ansible lit l'inventaire. Il exécute le **rôle `base`** dans la VM en passant par l'API Incus (pas de SSH) : paquets, fuseau horaire, mises à jour de sécurité automatiques. |
| 6 | `ansible-playbook verify.yml` | Ansible **vérifie** la VM réelle, avec 7 contrôles : Ubuntu 24.04, nombre de vCPU, RAM, disque, fuseau horaire, paquets, mises à jour automatiques. |

## Qui parle à qui

```
              vous
               │
   ┌───────────┴────────────┐
   v                        v
OpenTofu (tofu)          Ansible (ansible-playbook)
 lit *.tf + tfvars        lit inventory/hosts.yml (écrit par OpenTofu)
 écrit terraform.tfstate  connexion « community.general.incus »
 écrit hosts.yml ───────>   = lance la commande « incus exec »
   │ provider lxc/incus      │ CLI incus
   v                         v
   └──── API HTTPS : iaas.phorge.fr:443 ────┐
                                             v
                 Incus (3 serveurs) → projet groupe5 → vm-<prénom>
                                             ^
                              agent Incus DANS la VM : exécute les commandes d'Ansible
```

**Votre poste ne se connecte jamais directement à la VM.** Tout passe par l'API du cloud. C'est pour ça que l'IP privée de la VM (10.217.67.x) ne pose aucun problème, et qu'il n'y a ni SSH ni clé à gérer.

## Les fichiers, un par un

🔒 = reste sur votre poste : pas dans git, chacun a le sien.

**Le cœur : ce qu'il faut comprendre**

| Fichier | Rôle |
|---|---|
| `terraform/main.tf` | **la VM** : image, CPU, RAM, disque, profil réseau. Écrit aussi l'inventaire pour Ansible |
| `terraform/variables.tf` | les **réglages possibles**, leur valeur par défaut et leurs garde-fous (quota, format du prénom…) |
| `terraform/providers.tf` | **comment parler au cloud** : réutilise le remote `phorge` de la CLI incus |
| `terraform/versions.tf` | versions d'OpenTofu et des providers (`lxc/incus`, `hashicorp/local`) |
| `terraform/outputs.tf` | ce qui s'affiche après `apply` : nom, IP, ressources, commande d'accès |
| `ansible/site.yml` | le **playbook de configuration** : attend que la VM soit prête, puis applique le rôle `base` |
| `ansible/roles/base/tasks/main.yml` | **les actions de configuration** : paquets, fuseau horaire, mises à jour automatiques, message d'accueil |
| `ansible/roles/base/defaults/main.yml` | les **valeurs** du rôle : liste des paquets, fuseau horaire… |
| `ansible/ansible.cfg` | réglages d'Ansible : où sont l'inventaire, les rôles, les collections |
| 🔒 `terraform/terraform.tfvars` | **vos** réglages : `owner = "votre prénom"`, éventuellement `memory_mib`… |
| 🔒 `terraform/terraform.tfstate` | **l'état** : la mémoire d'OpenTofu (« j'ai créé vm-elodie ») |
| 🔒 `ansible/inventory/hosts.yml` | **généré** par OpenTofu : « la VM s'appelle vm-elodie, on la joint par incus » |

**Le confort : facultatif, pour aller plus loin**

| Fichier | Rôle |
|---|---|
| `vm.sh` | menu et commandes qui enchaînent tout, avec garde-fous (quota, VM d'un autre), tests et instantanés |
| `ansible/verify.yml` + `roles/base/tasks/verify.yml` | les tests de la VM réelle |
| `ansible/check-inventory.yml` | garde-fou : Ansible refuse de tourner s'il n'y a aucune VM dans l'inventaire |
| `ansible/requirements.yml` | la collection `community.general`, en version figée (elle fournit la connexion `incus`) |
| `terraform/tests/` | 9 tests hors ligne (`tofu test`) : consigne respectée, valeurs interdites refusées |
| `terraform/terraform.tfvars.example` | modèle de réglages, à copier en `terraform.tfvars` |
| `terraform/.terraform.lock.hcl` | versions exactes des providers, pour que tout le monde ait les mêmes |
| `ansible/.ansible-lint`, `ansible/.yamllint` | règles de qualité du code Ansible |
| `.gitignore`, `.gitattributes` | fichiers perso exclus de git ; fins de ligne Unix (sinon Windows casse `vm.sh`) |
| 🔒 `terraform/.terraform/`, 🔒 `ansible/collections/` | téléchargements (provider, collection) |

## `providers.tf` : la « prise » vers le cloud

Les autres fichiers `.tf` décrivent **ce que l'on veut** : la VM, les réglages, ce qu'on affiche. `providers.tf` décrit **comment OpenTofu se branche au cloud**.

Un *provider* est un **pilote**, comme celui d'une imprimante. OpenTofu ne sait pas parler seul à Incus (ni à AWS, ni à Azure) : il télécharge un pilote par plateforme.
- `versions.tf` dit **quel** pilote télécharger : `lxc/incus`.
- `providers.tf` dit **comment le brancher**.

```hcl
provider "incus" {
  default_remote = var.incus_remote   # le serveur à utiliser : "phorge"
  remote {
    name = var.incus_remote           # celui branché avec « incus remote add phorge … »
  }
  config_dir = …                      # correctif Mac (voir ci-dessous)
}
```

- **`remote { name = "phorge" }`** : « utilise le serveur *phorge* de ma CLI incus ». Il n'y a ni adresse ni mot de passe dans le fichier : le pilote prend l'adresse et le jeton SSO là où la CLI les a rangés. Sans ce bloc, il chercherait un Incus installé sur le poste lui-même, et échouerait.
- **`config_dir`** (et le bloc `locals`) : sur Mac, la CLI range sa configuration dans `~/Library/Application Support/incus`, alors que le pilote ne regarde que le chemin Linux, `~/.config/incus`. La ligne dit : « si le dossier Mac existe, utilise-le ; sinon, garde le chemin par défaut ».

Sur Linux, le fichier se réduirait aux 4 lignes `provider`, `default_remote` et `remote`.

## Où est la connexion SSO

- **Le serveur d'identité** est `auth.phorge.fr` : c'est la page de connexion « Phorge ».
- **La connexion se fait une seule fois** avec `incus remote add phorge … --auth-type=oidc`. Vous vous connectez dans le navigateur, et le serveur remet un **jeton** à la CLI.
- **Le jeton est rangé sur votre poste**, jamais dans le dépôt :
  - Mac : `~/Library/Application Support/incus/` ;
  - Linux et WSL : `~/.config/incus/`.

  On y trouve `config.yml` (le remote `phorge` : adresse, `auth_type: oidc`, projet) et `oidctokens/phorge.json` (le jeton : **secret, à ne jamais partager**).
- **Qui s'en sert :**
  - la CLI `incus` ;
  - **OpenTofu**, par le bloc `remote { name = "phorge" }` de `providers.tf`. Sur Mac, ce fichier lui indique le bon dossier ;
  - **Ansible**, indirectement : il lance la CLI `incus`.
- **Quand le jeton expire**, une commande affiche un lien `auth.phorge.fr/device?code=…` : l'ouvrir pour se reconnecter.

Résultat : chacun utilise sa propre identité, et le code peut être publié sans risque.

## Modifier, annuler, supprimer : ce qui se passe vraiment

- **Modifier.** On change `memory_mib = 1536`. Le plan affiche `~ "limits.memory" = "1024MiB" -> "1536MiB"` : la VM est modifiée **sur place**. Incus ajoute la RAM **à chaud**, en 3 s, sans redémarrage.
  - Les lignes `-` sur l'IP ou les interfaces, suivies de `(known after apply)`, ne suppriment rien. Ce sont des valeurs que le serveur renverra après l'application.
  - « 1 to add, 1 to destroy » désigne l'inventaire Ansible, un fichier local réécrit. Ce n'est pas la VM.
- **Annuler.** On remet l'ancienne valeur, puis `tofu apply`. On peut ajouter de la RAM à un système qui tourne, mais pas lui en retirer : une **baisse** demande donc un redémarrage (`incus restart vm-<prénom>`).
- **Revenir en arrière dans la VM.** Avec un instantané (`incus snapshot create`, puis `incus snapshot restore`), ou plus simplement `./vm.sh instantane` et `./vm.sh restaurer`.
- **Supprimer.** `tofu destroy` supprime **seulement** ce qui est dans **votre** état, puis rend la place dans le quota.
- **Si la VM est supprimée à la main** dans la console, le prochain `tofu plan` voit qu'elle manque et propose de la recréer. Le code reste la référence.

## Vocabulaire

| Terme | Sens |
|---|---|
| déclaratif | on décrit le résultat voulu, l'outil calcule quoi faire (à l'inverse d'un script « fais ceci, puis cela ») |
| état (`tfstate`) | la mémoire d'OpenTofu : ce qu'il a créé |
| plan / apply | le plan montre ce qui va changer ; apply le fait |
| provider | extension d'OpenTofu qui parle à une API (ici `lxc/incus`) |
| remote | un serveur Incus connu de la CLI (ici `phorge`) |
| playbook | fichier Ansible qui dit quoi faire et sur quelles machines (`site.yml`) |
| rôle | bloc de configuration Ansible réutilisable (`roles/base`) |
| inventaire | liste des machines qu'Ansible doit configurer |
| idempotent | relancer ne change rien si tout est déjà en place (`changed=0`) |
| cloud-init | prépare la VM à son tout premier démarrage |
| agent Incus | service dans la VM qui permet `incus exec`, et donc Ansible |
| à chaud | sans redémarrer |
| instantané | point de retour : disque et configuration de la VM à un instant |

## Pourquoi ces choix

| Choix | Raison |
|---|---|
| OpenTofu plutôt que des commandes `incus` à la main | déclaratif : le plan montre tout avant d'agir, et l'état permet de modifier ou supprimer exactement ce qui a été créé |
| OpenTofu plutôt que Terraform | même langage, mais licence libre (Terraform a changé de licence en 2023). Le code fonctionne avec les deux |
| Ansible en plus d'OpenTofu | OpenTofu gère l'**infrastructure** (la VM existe, avec sa taille), Ansible la **configuration** (ce qu'il y a dedans) |
| Ansible via l'API Incus, sans SSH | la VM n'a qu'une adresse privée : pas de clé ni de bastion à gérer |
| Inventaire généré par OpenTofu | le nom et la taille ne sont écrits qu'une fois, dans les `.tf` |
| Disque de 10 GiB au lieu de 30 | ménage le quota disque du groupe (65 GiB au total) |
| État local, propre à chacun | chacun gère sa VM. Un état partagé servirait pour des ressources communes |
| Versions figées (fichier de verrouillage, collection) | même résultat sur tous les postes |

**Limites connues**
- Testé seulement sur macOS. Linux et WSL suivent la même logique, mais n'ont pas été joués.
- L'état OpenTofu est local : il faut le garder sur sa machine.
- Ansible a besoin de la CLI `incus` sur sa machine : pas de Windows natif, seulement WSL.
