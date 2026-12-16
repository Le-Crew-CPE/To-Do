# Dépannage

[← Retour au README](../README.md)

| Message | Cause | Que faire |
|---|---|---|
| `dial tcp …:8443: i/o timeout` | remote créé sans `:443` | `incus remote remove phorge`, puis le recréer avec `https://iaas.phorge.fr:443` ([installation](installation.md#2-se-connecter-au-cloud-dans-le-même-terminal-que-le-reste)) |
| lien `auth.phorge.fr/device?code=…` | session SSO expirée | ouvrir le lien et se connecter, la commande repart |
| `Invalid value for variable` / `owner : son prénom…` | réglage interdit dans `terraform.tfvars` (prénom pas remplacé, trop de RAM…) | le message dit quelle valeur pose problème et pourquoi : corriger le fichier |
| `tofu apply` demande `var.owner … Enter a value` | `terraform.tfvars` absent | Ctrl-C, puis `cp terraform.tfvars.example terraform.tfvars` et y mettre son prénom |
| `Incus socket with write permissions not found` | OpenTofu ne trouve pas la connexion de la CLI incus | vérifier que `incus list phorge:` marche **dans le même terminal**. Sinon, `export INCUS_CONF=<dossier de config incus>` |
| refus du serveur : `limits.instances`, `limits.cpu`, `limits.memory` | quota du groupe dépassé (2 VM, 2 vCPU, 3 GiB pour tous) | `incus list phorge:` pour voir qui occupe ; attendre une place, ou réduire `cpu` / `memory_mib` |
| `Instance "vm-x" already exists` | une VM de ce nom existe, mais pas dans votre état (nouveau clone, autre PC, état perdu, VM créée à la main) | si c'est la vôtre : `tofu import incus_instance.vm 'phorge:groupe5/vm-x,image=images:ubuntu/noble/cloud'` ; sinon, choisir un autre `owner` |
| `tofu destroy` ne supprime rien, mais la VM existe | état perdu | `incus delete vm-<prénom> --force` (vérifier que c'est bien la vôtre) |
| `the connection plugin 'community.general.incus' was not found` | collection Ansible absente ou trop ancienne | `cd ansible && ansible-galaxy collection install -r requirements.yml -p collections` |
| `incus: command not found` ou `The remote "phorge" doesn't exist` pendant Ansible | pas de CLI incus, ou pas de remote, là où tourne Ansible | installer `incus` et refaire `incus remote add` dans **le même** terminal (WSL sous Windows) |
| `Aucune VM dans l'inventaire` | VM pas encore créée (`tofu apply`), ou dépôt sous `/mnt/c` (WSL) | `tofu apply` d'abord ; sous WSL, cloner dans `~` |
| `/usr/bin/env: 'bash\r'` | fins de ligne Windows | cloner depuis WSL, pas depuis Windows |
| `UNREACHABLE` juste après un redémarrage | l'agent Incus de la VM n'est pas encore prêt | attendre une dizaine de secondes et relancer |
| test RAM : « 1536 MiB donnés à la VM au lieu de 1024 » | une baisse de RAM ne s'applique qu'au redémarrage | `incus restart vm-<prénom>`, puis relancer `verify.yml` |
| Linux affiche 828 MiB pour 1 GiB (`free`, `htop`) | le noyau et le firmware gardent une partie de la RAM | normal : la RAM donnée à la VM (`lsmem`) fait bien 1024 MiB |

Messages propres à `vm.sh` :

| Message | Signification |
|---|---|
| `Le groupe a déjà 2 VM sur 2` | quota plein : le script refuse de créer, et affiche à qui sont les VM |
| `… n'est pas gérée par ce dossier` | garde-fou : la VM visée n'est pas dans votre état, donc c'est celle d'un autre |
| `❌ ÉCHEC` | l'action s'est arrêtée : la cause est dans le message rouge juste au-dessus |
