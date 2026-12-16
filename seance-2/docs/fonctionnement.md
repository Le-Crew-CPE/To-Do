# Comment ça fonctionne

[← Retour au README](../README.md)

## L'idée

La séance 1 créait **une** VM. Ici, on crée **une petite infrastructure** :
- **OpenTofu** crée les VM et la clé SSH qui les relie ;
- **cloud-init** prépare chaque VM à son premier démarrage : paquets, utilisateur, clés, configuration d'Ansible ;
- **Ansible**, depuis `ansible-server`, configure `docker-server` **par SSH** : il y installe Docker.

C'est le modèle classique : un **nœud de contrôle** gère des **machines cibles**. Pour gérer une machine de plus, on l'ajoute à l'inventaire.

## Ce qui se passe, étape par étape

| # | Commande | Ce qui se passe |
|---|---|---|
| 1 | `tofu apply` | OpenTofu génère une paire de clés **ED25519** (`tls_private_key.ansible`). |
| 2 | (apply) | Pour chaque entrée de `local.vms`, il remplit le modèle cloud-init (`templatefile`) et crée la VM (`for_each`). |
| 3 | 1er démarrage `ansible-server` | cloud-init installe `ansible`, `git`, `python3`, `sshpass` et crée `admin`. Il écrit la **clé privée**, `ansible.cfg` et `inventory.ini` dans `/home/admin`. |
| 4 | 1er démarrage `docker-server` | cloud-init installe `openssh-server`, `python3` et `sudo`. Il crée `admin` avec la **clé publique** d'Ansible, durcit `sshd` et le démarre. |
| 5 | `ansible docker -m ping` | Depuis `ansible-server`, Ansible se connecte en SSH à `docker-server.incus` avec la clé privée. |
| 6 | `ansible-playbook install_docker.yml` | Ansible ajoute le dépôt officiel Docker, installe Docker Engine et le plugin Compose, puis démarre le service. |

## Qui parle à qui

```
                    vous
                     │
        ┌────────────┴──────────────┐
        v                           v
  OpenTofu (tofu)              CLI incus
  provider lxc/incus           (file push, exec)
  provider hashicorp/tls            │
        │                           │
        └── API HTTPS : iaas.phorge.fr:443 ──┐
                                             v
                       Incus → projet groupe5 (réseau privé 10.217.67.x)
              ┌──────────────────────────────┴─────────────┐
              v                                            v
      ansible-server                 SSH :22        docker-server
      ansible + clé privée  ───────────────────────>  sshd + clé publique
      ~/ansible/inventory.ini     (docker-server.incus)    Docker Engine
```

- **Votre poste ne fait pas de SSH vers les VM** : tout passe par l'API Incus (`incus exec`, `incus file push`).
- **Le SSH se fait uniquement entre les deux VM**, sur le réseau privé du projet. Le nom `docker-server.incus` est résolu par le DNS du réseau Incus.

## Les fichiers, un par un

🔒 = reste sur votre poste : ne pas le versionner.

| Fichier | Rôle |
|---|---|
| `main.tf` | **le cœur** : la clé SSH, la liste des VM (`local.vms`) et la ressource `incus_instance.vm`. Le provisioner Ansible, commenté, est à la fin |
| `variables.tf` | les réglages possibles : image, CPU, RAM, nom du remote |
| `terraform.tfvars` | les valeurs de ces réglages |
| `provider.tf` | **comment parler au cloud** : le remote `phorge` en OIDC, avec la config de la CLI incus |
| `versions.tf` | les providers : `lxc/incus` (les VM) et `hashicorp/tls` (la clé SSH) |
| `yml/cloud-init-ansible.yaml` | modèle cloud-init du **nœud de contrôle** : Ansible, clé privée, `ansible.cfg`, inventaire |
| `yml/cloud-init-managed.yaml` | modèle cloud-init d'une **machine gérée** : sshd durci, clé publique d'Ansible |
| `ansible-playbook/install_docker.yml` | le **playbook** : installe Docker sur le groupe `docker` (Debian/Ubuntu et famille RHEL) |
| `.terraform.lock.hcl` | versions exactes des providers |
| 🔒 `terraform.tfstate` (+ `.backup`) | **l'état**. ⚠ Il contient la **clé privée SSH en clair** |
| 🔒 `.terraform/` | providers téléchargés |

## Les points clés du code

### Une ressource, plusieurs VM : `for_each`

```hcl
locals {
  vms = {
    "ansible-server" = { description = "...", user_data = templatefile(...) }
    "docker-server"  = { description = "...", user_data = templatefile(...) }
  }
}

resource "incus_instance" "vm" {
  for_each = local.vms
  name     = each.key
  ...
}
```

Les ressources s'appellent `incus_instance.vm["ansible-server"]` et `incus_instance.vm["docker-server"]`. Pour **ajouter une machine gérée**, il suffit d'une entrée de plus dans `local.vms` (avec `cloud-init-managed.yaml`), puis d'une ligne de plus dans l'inventaire.

### Des modèles cloud-init : `templatefile`

Les fichiers de `yml/` contiennent des trous `${...}`. `templatefile` les remplit avec les valeurs de `main.tf` :

| Trou | Valeur | Dans |
|---|---|---|
| `${hostname}` | nom de la VM | les deux |
| `${ansible_private_key_b64}` | clé privée, encodée en base64 | `cloud-init-ansible.yaml` |
| `${docker_host}` | `docker-server.incus` : la cible de l'inventaire | `cloud-init-ansible.yaml` |
| `${ansible_public_key}` | clé publique | `cloud-init-managed.yaml` |
| `${admin_ssh_key}` | votre clé personnelle | les deux (**non fournie** dans le code actuel) |

Le résultat va dans `cloud-init.user-data`, que la VM lit à son premier démarrage.

### La clé SSH générée par OpenTofu

`tls_private_key.ansible` crée la paire de clés **à chaque nouvel état**. Il n'y a rien à générer ni à copier à la main.
- La clé privée est encodée en **base64**, car elle tient sur plusieurs lignes et casserait le YAML. cloud-init la décode (`encoding: b64`) et l'écrit avec les droits `0600`.
- `defer: true` : le fichier n'est écrit qu'à la fin du démarrage, quand l'utilisateur `admin` existe. Sans cela, `owner: admin:admin` échouerait.

### Le durcissement SSH de docker-server

`/etc/ssh/sshd_config.d/10-ansible.conf` : port 22, **clé uniquement** (pas de mot de passe), **pas de root**, seul `admin` peut se connecter. `admin` a `sudo` sans mot de passe : c'est ce dont Ansible a besoin pour `become: true`.

### Automatiser le playbook

À la fin de `main.tf`, la ressource `terraform_data.install_docker` est commentée. Une fois décommentée, `tofu apply` enchaîne tout :
1. elle attend que `/var/lib/cloud/instance/boot-finished` existe sur les deux VM : cloud-init a fini ;
2. elle pousse le playbook sur `ansible-server` et l'exécute (les mêmes commandes que l'étape 4 du README) ;
3. `triggers_replace = filesha256(...)` : si le playbook change, le prochain `apply` le relance.

Elle utilise `var.incus_remote_name` : la valeur doit être `phorge` (c'est le cas dans `terraform.tfvars`).

## Modifier : ce qui se passe vraiment

- **CPU ou RAM** (`vm_cpu`, `vm_memory`) : la VM est modifiée **sur place** (`~` dans le plan).
- **Un fichier cloud-init** : le plan affiche aussi `~`, mais **rien ne change dans la VM**, car cloud-init ne tourne qu'au premier démarrage. Pour appliquer le changement, il faut recréer la VM :
  ```bash
  tofu apply -replace='incus_instance.vm["docker-server"]'
  ```
- **Le playbook** : on le relance simplement. Ansible est idempotent : il ne fait que ce qui manque.
- **Recréer seulement l'état** (`terraform.tfstate` perdu) : une nouvelle clé est générée. Les VM existantes ont l'ancienne, il faut donc les recréer.

## Vocabulaire

| Terme | Sens |
|---|---|
| nœud de contrôle | la machine où tourne Ansible (`ansible-server`) |
| machine gérée | une machine qu'Ansible configure (`docker-server`) |
| inventaire | liste des machines gérées, rangées en groupes (`[docker]`) |
| playbook | fichier Ansible : quoi faire, sur quel groupe |
| `become` | Ansible passe root avec `sudo` sur la cible |
| idempotent | relancer ne change rien si tout est déjà en place |
| cloud-init | prépare la VM à son tout premier démarrage |
| `templatefile` | fonction OpenTofu : remplit un modèle avec des valeurs |
| `for_each` | crée une ressource par entrée d'une map |
| provisioner `local-exec` | commande lancée sur votre poste pendant `tofu apply` |

## Pourquoi ces choix

| Choix | Raison |
|---|---|
| Ansible **dans une VM** plutôt que sur le poste | rien à installer localement. Le nœud de contrôle est lui-même créé par le code |
| SSH entre les VM | c'est le mode normal d'Ansible. La cible n'a besoin que de `sshd` et `python3` |
| Clé générée par OpenTofu | pas de clé à créer ni à copier à la main, et une clé propre à ce déploiement |
| Une ressource `for_each` plutôt qu'une ressource par VM | ajouter une VM = ajouter une entrée |
| Configuration d'Ansible écrite par cloud-init | `ansible-server` est prêt à l'emploi dès le premier démarrage |
| Dépôt officiel Docker plutôt que le paquet `docker.io` | version récente, avec les plugins `buildx` et `compose` |

**Limites connues**
- L'état contient la clé privée en clair : ne pas le versionner ni le partager.
- `host_key_checking = False` : Ansible ne vérifie pas l'identité de `docker-server`. C'est acceptable sur un réseau privé de TP, pas en production.
- La variable `incus_address` est déclarée mais pas utilisée : l'adresse est écrite en dur dans `provider.tf`.
- L'inventaire est écrit en dur dans `cloud-init-ansible.yaml` : une seule cible, `${docker_host}`.
