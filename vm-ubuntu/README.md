# VM Ubuntu sur l'IaaS Phorge : OpenTofu + Ansible

Une VM **Ubuntu 24.04** (1 vCPU, 1 GiB de RAM, disque 10 GiB), **créée par OpenTofu** et **configurée par Ansible**, dans le projet `groupe5`.
Chacun déploie la sienne, nommée `vm-<prénom>`. ✅ Testé en vrai le 14/12/2026 : voir le [rapport de test](RAPPORT-TEST.md).

## Qui fait quoi

| Outil | Son rôle | Ses fichiers |
|---|---|---|
| **OpenTofu** (le Terraform libre) | crée, modifie et supprime la VM | `terraform/main.tf` (la VM), `terraform/variables.tf` (les réglages possibles) |
| **Ansible** | configure l'intérieur de la VM : paquets, fuseau horaire, mises à jour automatiques | `ansible/site.yml`, qui applique le rôle `ansible/roles/base/tasks/main.yml` |
| **Incus** (le cloud du prof) | fait tourner la VM | rien à écrire : on lui parle par son API, `https://iaas.phorge.fr:443` |

```
terraform.tfvars ──> OpenTofu ──── API Incus ────> crée vm-<prénom>
                        │ écrit l'inventaire (nom et taille de la VM)
                        v
                     Ansible ──── API Incus ────> configure la VM (comme « incus exec », sans SSH)
```

## Les commandes

Avant la première fois : installer les outils et se connecter au cloud ([docs/installation.md](docs/installation.md)).

```bash
cd vm-ubuntu/terraform
cp terraform.tfvars.example terraform.tfvars   # puis y remplacer prenom par son prénom
tofu init                                      # la 1re fois : télécharge le provider Incus
tofu apply                                     # affiche le plan ; répondre yes : crée vm-<prénom>

cd ../ansible
ansible-playbook site.yml                      # configure la VM
ansible-playbook verify.yml                    # vérifie : Ubuntu 24.04, 1 vCPU, 1024 MiB, disque, paquets…

cd ../terraform
tofu destroy                                   # répondre yes : supprime la VM et rend la place au groupe
```

| Je veux… | Ce que je fais (dans `terraform/`) |
|---|---|
| voir ce qui changerait, sans rien toucher | `tofu plan` |
| **modifier** la VM (ex. la RAM) | changer `memory_mib` dans `terraform.tfvars`, puis `tofu apply`. Le plan affiche `~ update in-place` : la VM est modifiée, pas recréée |
| **annuler** une modification | remettre l'ancienne valeur, puis `tofu apply`. Une *baisse* de RAM ne s'applique qu'au redémarrage : `incus restart vm-<prénom>` |
| **supprimer** la VM | `tofu destroy` |

## Les variables (`terraform/terraform.tfvars`)

| Variable | Par défaut | Rôle |
|---|---|---|
| `owner` | **à remplir** | son prénom (minuscules sans accent) : la VM s'appelle `vm-<owner>` |
| `cpu` | `1` | nombre de vCPU (1 ou 2) |
| `memory_mib` | `1024` | RAM en MiB : 1024 = 1 GiB (de 512 à 3072, par multiples de 128) |
| `disk_gib` | `10` | disque système en GiB (de 5 à 30) |
| `image` | `images:ubuntu/noble/cloud` | Ubuntu 24.04 LTS |

Les autres variables (`incus_remote`, `incus_project`, `timezone`, `storage_pool`) ont déjà la bonne valeur. Une valeur interdite, par exemple plus que le quota du groupe, est refusée **avant** de toucher au serveur.

## En option : `vm.sh`, la même chose avec un menu

`./vm.sh` ouvre un tableau de bord. On y voit l'état de sa VM, ses réglages et le quota du groupe, et chaque action a un numéro.
Il enchaîne les commandes ci-dessus et affiche chacune en bleu. Il ajoute aussi des garde-fous et des tests :
- il refuse de créer une VM si le quota est plein ;
- il refuse de toucher la VM d'un autre ;
- il vérifie qu'un 2ᵉ passage d'Ansible ne change rien ;
- il gère les instantanés.

`./vm.sh aide` liste toutes ses commandes.

## Règles du groupe

- **2 VM au maximum pour nous 5** : supprimer sa VM après usage (`tofu destroy`).
- **Ne pas perdre `terraform/terraform.tfstate`.** C'est la mémoire d'OpenTofu, le seul lien avec votre VM. Il n'est pas dans git, et chacun a le sien.
- Ne toucher qu'à **sa** VM.

## Pour aller plus loin

| Document | Contenu |
|---|---|
| [docs/installation.md](docs/installation.md) | installer les outils (Mac, Linux, Windows avec WSL) et se connecter au cloud |
| [docs/fonctionnement.md](docs/fonctionnement.md) | chaque fichier expliqué, qui parle à qui, où est la connexion SSO, vocabulaire, choix techniques |
| [docs/depannage.md](docs/depannage.md) | messages d'erreur, et quoi faire |
| [RAPPORT-TEST.md](RAPPORT-TEST.md) | le test réel, étape par étape, avec les résultats |
