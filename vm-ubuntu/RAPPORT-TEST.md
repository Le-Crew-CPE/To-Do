# Rapport de test : VM Ubuntu (OpenTofu + Ansible)

**Testé le 14/12/2026, de 15:33 à 15:52, par Martial Laubier**, sur l'IaaS Phorge (projet `groupe5`).
Résultat : **tout le cycle de vie fonctionne.** La VM a été déployée, vérifiée, modifiée, remise comme avant, restaurée depuis un instantané, puis supprimée. Le quota du groupe a été rendu à la fin.

## Environnement

| Élément | Version |
|---|---|
| Poste | macOS |
| OpenTofu | 1.12.6 |
| Provider `lxc/incus` / `hashicorp/local` | 1.2.1 / 2.9.1 (figés dans `.terraform.lock.hcl`) |
| Client et serveur Incus | 7.7 / 7.7 (cluster de 3 nœuds `comp-opti-0[1-3]`) |
| Ansible | core 2.22.1, collection `community.general` 14.1.0 |
| Image | `images:ubuntu/noble/cloud`, Ubuntu 24.04 LTS du 12/12/2026 |

## Résultats

| # | Étape | Commande | Résultat |
|---|---|---|---|
| 0 | Qualité du code (hors ligne) | `./vm.sh qualite` | ✅ `tofu fmt` et `validate` OK, `tofu test` **4/4**, ansible-lint **0 erreur** (profil le plus strict, « production »), yamllint et shellcheck OK |
| 1 | Pré-vérifications | `./vm.sh verifier` | ✅ connecté en `laubier.martial@phorge.fr`, quota libre (0 VM sur 2) |
| 2 | Plan | `./vm.sh plan` | ✅ `Plan: 2 to add` (la VM + l'inventaire Ansible) |
| 3 | **Déployer** | `./vm.sh deployer` | ✅ VM créée en **2 min 33 s** (1er téléchargement de l'image) sur `comp-opti-03`, IP `10.217.67.2`. Ansible : `ok=10 changed=2 failed=0`. Total : **4 min 32 s** |
| 4 | **Vérifier** | `./vm.sh tester` | ✅ **13 contrôles OK** (détail ci-dessous). Idempotence : 2ᵉ passage d'Ansible `changed=0` |
| 5 | **Modifier** (RAM 1 GiB → 1,5 GiB) | `./vm.sh deployer -var memory=1536MiB` | ✅ `~ update in-place`, appliqué **à chaud en 3 s**, sans redémarrage, même IP. Tests OK : 1536 MiB |
| 6 | **Annuler la modification** (retour à 1 GiB) | `./vm.sh deployer`, puis `./vm.sh redemarrer` | ✅ configuration remise en 3 s. ⚠️ Une **baisse** de RAM ne s'applique qu'au redémarrage : les tests l'ont **détecté** (`1536 MiB au lieu de 1024`). Après `redemarrer`, tests OK : 1024 MiB |
| 7 | **Annuler avant d'appliquer** | `./vm.sh deployer -var memory=2GiB`, puis répondre `n` | ✅ « Annulé : rien n'a été changé ». VM restée à 1 GiB, aucun fichier de plan restant |
| 8 | **Revenir en arrière** (instantané) | `./vm.sh instantane avant-test`, puis `./vm.sh restaurer avant-test` | ✅ erreur simulée (fichier parasite, `htop` désinstallé), restauration en **25 s** : fichier disparu, `htop` revenu |
| 9 | Redémarrer | `./vm.sh redemarrer` | ✅ VM prête (agent Incus répond) en 19 s |
| 10 | **Supprimer** | `./vm.sh supprimer` | ✅ `Destroy complete! Resources: 2 destroyed` en **13 s**. Quota rendu : 0 instance, 0 CPU, 0 RAM |

### Détail des contrôles de `verify.yml` (étape 4)

| Contrôle | Attendu | Mesuré |
|---|---|---|
| Système | Ubuntu 24.04 | Ubuntu 24.04 |
| vCPU | 1 | 1 |
| RAM donnée à la VM (`lsmem`) | 1024 MiB | 1024 MiB (828 MiB visibles par Linux) |
| Disque système | 10 GiB | 9,5 GiB utilisables |
| Fuseau horaire | Europe/Paris | Europe/Paris |
| Paquets de base | ca-certificates, curl, htop, vim, unattended-upgrades | tous présents |
| Mises à jour automatiques | service activé et démarré | activé et démarré |
| Idempotence | 2ᵉ passage sans changement | `changed=0` |

## Ce que le test a appris (déjà corrigé dans le code)

| Constat | Explication | Correction |
|---|---|---|
| `Incus socket with write permissions not found` au 1er `apply` | le provider v1.2.1 cherche la configuration de la CLI dans `~/.config/incus`, or sur Mac elle est dans `~/Library/Application Support/incus` | `vm.sh` exporte `INCUS_CONF`. Sous Windows, voir le README |
| même erreur, 2ᵉ cause | `default_remote` est ignoré si le remote n'est pas déclaré dans le provider | bloc `remote { name = "phorge" }` sans adresse dans `providers.tf` |
| `timeouts` refusé | la doc en ligne décrit une version plus récente du provider | bloc retiré |
| RAM mesurée à 828 MiB pour 1 GiB | Linux (`MemTotal`) ne compte pas la mémoire gardée par le noyau et le firmware | le test lit la RAM donnée à la VM (`lsmem`), qui est exacte |
| Une baisse de RAM ne s'applique pas tout de suite | Incus ajoute de la RAM à chaud mais n'en retire qu'au redémarrage | commande `./vm.sh redemarrer`, et rappel automatique après un changement de CPU ou de RAM |
| Ansible « UNREACHABLE » juste après un redémarrage | `incus restart` rend la main avant que l'agent de la VM réponde | `redemarrer` et `restaurer` attendent l'agent ; `verify.yml` commence par `wait_for_connection` |

## État laissé sur l'IaaS

- **Aucune VM** : `vm-martial` est supprimée et le quota est libre pour le groupe.
- L'image Ubuntu reste **en cache** dans le projet (329 MiB sur 65 GiB). C'est le fonctionnement normal d'Incus, `cached=true` : le prochain déploiement est plus rapide, et Incus l'efface seul après quelques jours sans usage. Pour la retirer tout de suite : `incus image list`, puis `incus image delete <empreinte>`.

> Après le test réel, l'expression qui calcule la RAM dans `verify.yml` a été coupée en deux lignes, pour la longueur de ligne exigée par ansible-lint. Le résultat est vérifié hors ligne (1024), et `./vm.sh qualite` repasse entièrement.
