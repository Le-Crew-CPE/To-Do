# Installation (une seule fois)

[← Retour au README](../README.md)

Trois étapes :
1. les outils ;
2. la connexion au cloud ;
3. les réglages.

## 1. Les outils

| Outil | À quoi il sert |
|---|---|
| `tofu` (OpenTofu) | créer, modifier et supprimer les VM |
| `incus` (la CLI Incus) | se connecter au cloud, entrer dans les VM, leur envoyer des fichiers |

**Ansible n'est pas nécessaire sur votre poste** : cloud-init l'installe dans `ansible-server`, et c'est là qu'il tourne.

**Arch Linux**

```bash
sudo pacman -S opentofu incus
```

**Mac**

```bash
brew install opentofu incus
```

**Ubuntu**

```bash
# OpenTofu : https://opentofu.org/docs/intro/install/deb/
# Client Incus 6 ou plus : https://github.com/zabbly/incus (le paquet d'Ubuntu 24.04 est trop ancien)
```

Vérifier :

```bash
tofu version && incus --version
```

## 2. Se connecter au cloud

```bash
incus remote add phorge https://iaas.phorge.fr:443 --auth-type=oidc --project groupe5
incus list phorge:          # doit répondre, même vide
```

- Le `:443` est **obligatoire** : sans lui, la CLI essaie le port 8443, qui ne répond pas.
- La commande affiche un lien `https://auth.phorge.fr/device?code=…`. L'ouvrir et se connecter avec son compte Phorge.
- OpenTofu réutilise cette connexion (`provider.tf` lit `~/.config/incus`). Il n'y a aucun mot de passe dans le code.

Le nom `phorge` est écrit en dur dans `provider.tf` : le remote doit porter ce nom.

## 3. Les réglages

Les valeurs sont dans `terraform.tfvars` :

```hcl
incus_address     = "https://iaas.phorge.fr:443"
incus_remote_name = "phorge"
vm_cpu            = 1        # par VM
vm_memory         = "1GiB"   # par VM
```

Le quota du groupe est de **2 VM, 2 vCPU et 3 GiB au total**. Avec 2 VM de 1 vCPU, le groupe est déjà au maximum de VM et de vCPU : vérifier avec `incus list phorge:` que personne d'autre n'occupe de place avant `tofu apply`.

**Clé SSH personnelle.** Les deux fichiers cloud-init ajoutent `${admin_ssh_key}` aux clés autorisées de l'utilisateur `admin`. Cette clé doit être fournie à `templatefile` dans `main.tf`. Dans le code actuel, elle ne l'est pas : voir [dépannage](depannage.md#vars-map-does-not-contain-key-admin_ssh_key).

C'est prêt : retour aux [commandes du README](../README.md#les-commandes).
