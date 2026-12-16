# Installation (une seule fois)

[← Retour au README](../README.md)

Trois étapes :
1. les outils ;
2. la connexion au cloud ;
3. ses réglages.

## 1. Les outils

| Outil | À quoi il sert |
|---|---|
| `tofu` (OpenTofu) | créer, modifier et supprimer la VM |
| `incus` (la CLI Incus) | se connecter au cloud ; Ansible s'en sert aussi pour joindre la VM |
| `ansible` | configurer la VM |

**Mac**

```bash
brew install opentofu incus ansible
```

**Linux (Ubuntu 24.04 ou plus récent)**, non testé

```bash
sudo apt update && sudo apt install -y git pipx
pipx install --include-deps ansible     # Ansible récent (celui d'apt est trop ancien)
# OpenTofu : https://opentofu.org/docs/intro/install/deb/
# Client Incus 6 ou plus : https://github.com/zabbly/incus (le paquet incus-client d'Ubuntu 24.04 est trop ancien)
```

**Windows : tout se fait dans WSL**, non testé

Ansible ne tourne pas sous Windows. En plus, Ansible joint la VM en lançant la commande `incus` sur la machine où il tourne. On installe donc **tout** dans WSL, pas avec winget :

```powershell
wsl --install -d Ubuntu-24.04      # une seule fois, puis ouvrir « Ubuntu »
```

Ensuite, dans le terminal Ubuntu, suivre la partie **Linux**. Cloner le dépôt **dans `~`**, jamais dans `/mnt/c/…` : là, Ansible ignore sa configuration et les fins de ligne Windows cassent les scripts.

```bash
cd ~ && git clone git@github.com:Le-Crew-CPE/To-Do.git
```

Vérifier :

```bash
tofu version && incus --version && ansible --version
```

## 2. Se connecter au cloud (dans le même terminal que le reste)

```bash
incus remote add phorge https://iaas.phorge.fr:443 --auth-type=oidc --project groupe5
incus remote switch phorge
incus list          # doit répondre, même vide
```

- Le `:443` est **obligatoire** : sans lui, la CLI essaie le port 8443, qui ne répond pas.
- La commande affiche un lien `https://auth.phorge.fr/device?code=…`. L'ouvrir dans le navigateur et se connecter avec son compte Phorge.
- C'est la seule connexion à faire : OpenTofu et Ansible la réutilisent. Il n'y a aucun mot de passe dans le code (voir [fonctionnement.md](fonctionnement.md#où-est-la-connexion-sso)).

## 3. Ses réglages

```bash
cd vm-ubuntu/terraform
cp terraform.tfvars.example terraform.tfvars
```

Dans `terraform.tfvars`, remplacer `prenom` par son prénom, en minuscules sans accent : `owner = "elodie"`. Si deux personnes ont le même prénom : `thomas-b`.
Ce fichier n'est **pas** dans git (il est listé dans `.gitignore`) : chacun a le sien.

C'est prêt : retour aux [commandes du README](../README.md#les-commandes).
