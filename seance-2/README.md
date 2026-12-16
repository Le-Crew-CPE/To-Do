# Séance 2 : un serveur Ansible qui installe Docker

OpenTofu crée **deux VM Debian 13** sur le cloud Incus Phorge (projet `groupe5`) :

| VM | Rôle |
|---|---|
| `ansible-server` | le **nœud de contrôle** : Ansible y est installé, avec sa configuration et son inventaire |
| `docker-server` | la **machine gérée** : SSH sur le port 22, accès par clé uniquement. Ansible y installe Docker |

OpenTofu génère aussi une **paire de clés SSH** : la clé privée va sur `ansible-server`, la clé publique sur `docker-server`. Ansible peut donc se connecter sans mot de passe.

## La doc

| Page | Contenu |
|---|---|
| [docs/installation.md](docs/installation.md) | outils, connexion au cloud, réglages (une seule fois) |
| [docs/fonctionnement.md](docs/fonctionnement.md) | ce qui se passe, qui parle à qui, les fichiers un par un |
| [docs/depannage.md](docs/depannage.md) | messages d'erreur et solutions |

## Les commandes

Pour éviter de répéter `--project groupe5`, les commandes `incus` ci-dessous utilisent deux variables :

```bash
R=phorge P=groupe5
```

### 1. Créer les VM

```bash
tofu init       # télécharge les providers lxc/incus et hashicorp/tls
tofu plan       # "3 to add" : la clé SSH + 2 VM
tofu apply      # crée tout (répondre yes)
incus list $R: --project $P
```

### 2. Attendre la fin de cloud-init

cloud-init installe les paquets au premier démarrage. Cela prend quelques minutes :

```bash
for vm in ansible-server docker-server; do
  incus exec $R:$vm --project $P -- cloud-init status --wait
done
```

### 3. Vérifier qu'Ansible joint docker-server

```bash
incus exec $R:ansible-server --project $P -- su - admin -c 'cd ~/ansible && ansible docker -m ping'
# docker-server.incus | SUCCESS => { "ping": "pong" }
```

### 4. Installer Docker avec le playbook

On envoie le playbook sur `ansible-server`, puis on l'y exécute :

```bash
incus file push ansible-playbook/install_docker.yml $R:ansible-server/home/admin/ansible/install_docker.yml --project $P
incus exec $R:ansible-server --project $P -- chown admin:admin /home/admin/ansible/install_docker.yml
incus exec $R:ansible-server --project $P -- su - admin -c 'cd ~/ansible && ansible-playbook install_docker.yml'
```

Le playbook se termine en affichant la version de Docker. Si on le relance, il ne change rien (`changed=0`) : il est **idempotent**.

> Une version automatique de cette étape est déjà écrite, mais commentée, à la fin de `main.tf` (`terraform_data.install_docker`). Voir [fonctionnement.md](docs/fonctionnement.md#automatiser-le-playbook).

### 5. Vérifier Docker

```bash
incus exec $R:docker-server --project $P -- docker run --rm hello-world
```

### Nettoyage

```bash
tofu destroy    # supprime les 2 VM et la clé : le quota du groupe est libéré
```

## Commandes utiles

```bash
tofu validate                                     # vérifie la syntaxe (hors ligne)
tofu state list                                   # ressources gérées
incus exec $R:ansible-server --project $P -- bash # shell dans une VM
incus console $R:docker-server --project $P --show-log   # log de démarrage (cloud-init)
```
