# Dépannage

[← Retour au README](../README.md)

Dans les commandes : `R=phorge P=groupe5`.

## `vars map does not contain key "admin_ssh_key"`

`tofu validate` ou `tofu plan` s'arrête sur cette erreur avec le code actuel. Les deux fichiers de `yml/` utilisent `${admin_ssh_key}`, mais `main.tf` ne fournit pas cette valeur à `templatefile`.

Pour corriger, déclarer la clé dans `variables.tf` :

```hcl
variable "admin_ssh_key" {
  description = "Clé SSH publique personnelle, ajoutée à l'utilisateur admin des VM"
  type        = string
}
```

Puis ajouter `admin_ssh_key = var.admin_ssh_key` dans **les deux** appels `templatefile` de `main.tf`, et la valeur dans `terraform.tfvars` :

```hcl
admin_ssh_key = "ssh-ed25519 AAAA... vous@poste"   # contenu de ~/.ssh/id_ed25519.pub
```

Autre solution : supprimer les lignes `${admin_ssh_key}` des deux fichiers cloud-init. On entre alors dans les VM seulement avec `incus exec`.

## Tableau des erreurs

| Message | Cause | Que faire |
|---|---|---|
| `dial tcp …:8443: i/o timeout` | remote créé sans `:443` | `incus remote remove phorge`, puis le recréer avec `https://iaas.phorge.fr:443` |
| lien `auth.phorge.fr/device?code=…` | session SSO expirée | ouvrir le lien et se connecter, la commande repart |
| `Incus socket with write permissions not found` | OpenTofu ne trouve pas la config de la CLI | vérifier que `incus list phorge:` marche, et que le remote s'appelle bien `phorge` |
| refus du serveur : `limits.instances`, `limits.cpu`, `limits.memory` | quota du groupe dépassé (2 VM, 2 vCPU, 3 GiB au total) | `incus list phorge:` pour voir qui occupe. Ce TP prend à lui seul les 2 VM et les 2 vCPU |
| `Instance "…" already exists` | une VM de ce nom existe, mais pas dans votre état | si c'est la vôtre : `incus delete $R:<vm> --project $P --force`, puis `tofu apply` |
| `ansible: command not found` sur `ansible-server` | cloud-init pas encore terminé | `incus exec $R:ansible-server --project $P -- cloud-init status --wait` |
| `UNREACHABLE` … `Permission denied (publickey)` | cloud-init de `docker-server` pas fini, ou clés désaccordées (état recréé, VM ancienne) | attendre `cloud-init status --wait`. Sinon, recréer la VM : `tofu apply -replace='incus_instance.vm["docker-server"]'` |
| `UNREACHABLE` … `Connection refused` | `sshd` pas démarré sur `docker-server` | `incus exec $R:docker-server --project $P -- systemctl status ssh` |
| `Could not resolve hostname docker-server.incus` | le DNS du réseau Incus ne connaît pas le nom | remplacer le nom par l'IP (`incus list $R: --project $P`) dans `~/ansible/inventory.ini` |
| `No hosts matched` / `provided hosts list is empty` | Ansible lancé hors de `~/ansible`, donc sans `ansible.cfg` ni inventaire | lancer avec `su - admin -c 'cd ~/ansible && …'` |
| `the playbook: install_docker.yml could not be found` | playbook pas encore poussé sur `ansible-server` | refaire le `incus file push` (README, étape 4) |
| un fichier cloud-init modifié, mais aucun effet dans la VM | cloud-init ne tourne qu'au premier démarrage | `tofu apply -replace='incus_instance.vm["<vm>"]'` |
| `cloud-init status` : `status: error` | une étape de cloud-init a échoué | `incus exec $R:<vm> --project $P -- cat /var/log/cloud-init-output.log` |
| `docker: permission denied … docker.sock` en tant qu'`admin` | `admin` n'est pas dans le groupe `docker` (`docker_users: []`) | utiliser `sudo docker …`, ou mettre `docker_users: ["admin"]` dans le playbook et le relancer |

## Commentaires trompeurs dans le playbook

L'en-tête de `install_docker.yml` parle d'un groupe `docker_hosts` et de l'option `-K`. En réalité :
- le playbook vise le groupe **`docker`** (`hosts: docker`), qui est bien celui de l'inventaire ;
- `-K` (demander le mot de passe sudo) est **inutile** : `admin` a `sudo` sans mot de passe.
