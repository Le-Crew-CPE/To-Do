# Rapport de test : VM Ubuntu (OpenTofu + Ansible)

**Recette du code final : 14/12/2026, de 16:28 à 16:37 (8 min 49 s), par Martial Laubier, sur macOS.**
IaaS Phorge, projet `groupe5`. Une autre VM du groupe (`vm-louis-brunet-lecomte`) tournait pendant le test ; elle n'a pas été touchée.

**Résultat : 14 étapes sur 14 conformes.** Les deux échecs (étapes 6 et 10) sont **voulus** : ils prouvent que les garde-fous fonctionnent.

## Environnement

| Élément | Version |
|---|---|
| Poste | macOS (Linux et WSL : non testés) |
| OpenTofu | 1.12.6 |
| Provider `lxc/incus` / `hashicorp/local` | 1.2.1 / 2.9.1 (figés dans `.terraform.lock.hcl`) |
| Client et serveur Incus | 7.7 / 7.7 (cluster de 3 nœuds `comp-opti-0[1-3]`) |
| Ansible | core 2.22.1, collection `community.general` 14.1.0 (figée, installée dans `ansible/collections/`) |
| Image | `images:ubuntu/noble/cloud` : Ubuntu 24.04 LTS du 12/12/2026 |

## Résultats

| # | Étape | Commande | Attendu | Résultat |
|---|---|---|---|---|
| — | Qualité du code (hors ligne) | `./vm.sh qualite` | tout au vert | ✅ `tofu fmt` et `validate` OK, `tofu test` **9/9**, ansible-lint **profil production, 0 erreur**, yamllint et shellcheck OK |
| — | Le contrôle qualité bloque vraiment | `./vm.sh qualite` sur une copie avec un `.tf` mal formaté | échec | ✅ `rc=1`, « format (tofu fmt) : ÉCHEC » |
| 0 | Pré-vérifications | `./vm.sh verifier` | outils, connexion, place libre | ✅ connecté en tant que `laubier.martial@phorge.fr`, 1 VM sur 2 (celle de Louis) : place libre |
| 1 | **Déployer** | `./vm.sh deployer` | VM créée et configurée | ✅ VM créée en **1 min 01 s** (image déjà en cache) sur `comp-opti-01`, IP `10.217.67.3`. Ansible, avec mise à jour complète à la création : `changed=3 failed=0`. Total : **2 min 06 s** |
| 2 | **Vérifier** | `./vm.sh tester` | 7 vérifications OK, 2ᵉ passage `changed=0` | ✅ 7/7 (détail ci-dessous) ; idempotence `changed=0` |
| 3 | **Modifier** : `memory_mib = 1536` ajouté dans `terraform.tfvars` | `./vm.sh deployer` | modification sur place, à chaud | ✅ plan : `~ "limits.memory" = "1024MiB" -> "1536MiB"`, appliqué en **3 s**, sans redémarrage ni changement d'IP |
| 4 | Vérifier à 1536 | `./vm.sh tester` | 1536 MiB | ✅ « 1536 MiB donnés à la VM », 7/7, `changed=0` |
| 5 | **Annuler la modification** : ligne retirée | `./vm.sh deployer` | retour à 1024 dans la configuration, rappel de redémarrer | ✅ `"1536MiB" -> "1024MiB"` en 3 s, puis le rappel « une BAISSE s'applique au redémarrage » |
| 6 | Vérifier **avant** redémarrage | `./vm.sh tester` | **échec voulu** : la baisse n'est pas encore effective | ✅ « 1536 MiB donnés à la VM au lieu de 1024 » : le test détecte l'écart |
| 7 | Redémarrer | `./vm.sh redemarrer` | VM prête | ✅ redémarrée, et l'agent répond, en **20 s** |
| 8 | Vérifier à 1024 | `./vm.sh tester` | 1024 MiB | ✅ 7/7, `changed=0` |
| 9 | **Annuler avant d'appliquer** | `./vm.sh deployer -var memory_mib=2048`, puis réponse `n` | rien ne change | ✅ plan `1024MiB -> 2048MiB`, puis « Annulé : rien n'a été changé ». Configuration toujours à `1024MiB` |
| 10 | **Garde-fou** : viser la VM d'un autre | `./vm.sh redemarrer -var owner=louis-brunet-lecomte` | **refus voulu** | ✅ « vm-louis-brunet-lecomte n'est pas gérée par ce dossier : commande refusée ». Sa VM n'est pas touchée |
| 11 | **Revenir en arrière** (instantané) | `./vm.sh instantane avant-test` → erreur simulée → `./vm.sh restaurer avant-test` | état d'avant l'erreur | ✅ fichier parasite créé et `htop` désinstallé, puis restauration en **35 s** : fichier disparu, `htop` revenu |
| 12 | **Supprimer** | `./vm.sh supprimer` | VM supprimée, place rendue | ✅ `Plan: 2 to destroy`, VM supprimée en **13 s**. Quota : de 2 à 1 instance (reste celle de Louis) |
| 13 | État final | `incus list` | seule la VM de Louis | ✅ `vm-louis-brunet-lecomte` uniquement |

Le menu (`./vm.sh` sans argument) a été testé à part, dans un pseudo-terminal :
- tableau de bord affiché correctement ;
- action « État » ;
- « Modifier » avec une valeur interdite (4096 MiB) : refus affiché, `terraform.tfvars` inchangé ;
- « Modifier » avec 1536 : écrit dans `terraform.tfvars`, puis plan affiché.

### Les 7 vérifications de `verify.yml` (étape 2)

| Vérification | Attendu | Mesuré |
|---|---|---|
| Système | Ubuntu `noble` | Ubuntu 24.04 (noble) |
| vCPU | 1 | 1 |
| RAM donnée à la VM (`lsmem`) | 1024 MiB | 1024 MiB (828 MiB visibles par Linux, le reste est gardé par le noyau et le firmware) |
| Disque système | 10 GiB | 9,5 GiB utilisables |
| Fuseau horaire | Europe/Paris | Europe/Paris |
| Paquets de base | ca-certificates, curl, htop, vim, unattended-upgrades | tous présents |
| Mises à jour de sécurité automatiques | `APT::Periodic::Unattended-Upgrade = 1` et minuterie `apt-daily-upgrade` active | les deux OK |

Ansible affiche `ok=15` : ce nombre compte aussi les tâches qui ne font que lire l'état de la VM. Il y a **7 assertions**.

À chaque modification, le plan annonce « 1 to add, 1 to destroy » en plus de la mise à jour de la VM. Ce n'est que l'inventaire Ansible (un fichier local) qui est réécrit. La VM, elle, est modifiée sur place (`~ update in-place`).

## Historique

1. **Premier test (14/12, 15:33–15:52)**, avant relecture. Cycle complet OK. Il a mis au jour six problèmes, corrigés depuis :
   - le provider ne trouvait pas la configuration Incus sur Mac ;
   - `default_remote` est ignoré sans bloc `remote` ;
   - le bloc `timeouts` n'existe pas en v1.2.1 ;
   - le test RAM s'appuyait sur `MemTotal` au lieu de `lsmem` ;
   - une baisse de RAM n'est appliquée qu'au redémarrage ;
   - l'agent de la VM n'est pas prêt juste après un redémarrage.
2. **Relecture indépendante** (code et documentation), qui a trouvé entre autres :
   - le contrôle qualité réussissait même en cas d'erreur ;
   - une session SSO expirée figeait le script sans rien afficher ;
   - le parcours Windows ne pouvait pas marcher (tout doit se faire dans WSL) ;
   - le test regardait le mauvais service de mises à jour ;
   - l'idempotence était fragile (mise à jour complète à chaque passage) ;
   - `redemarrer` pouvait viser la VM d'un autre.
   Tout a été corrigé : voir l'historique git.
3. **Recette du code final (ce rapport)**, sur exactement le code poussé.

## Mise à jour du 15/12/2026

Changements depuis la recette du 14/12 :
- doc simplifiée : README d'une page, détail dans `docs/` ;
- `providers.tf` trouve tout seul la connexion Incus sur Mac (`config_dir`) : plus besoin d'`export INCUS_CONF` ;
- `vm.sh` : bandeaux de fin (✅ / ❌ / ↩️), étapes numérotées, entrée de menu 13 (démonstration du garde-fou).

Vérifications :

| Vérification | Résultat |
|---|---|
| `./vm.sh qualite` | ✅ tout au vert : fmt, validate, 9 tests, ansible-lint au profil production, yamllint, shellcheck |
| Connexion sans `INCUS_CONF`, en lecture seule (source de données `incus_project`) | ✅ le projet « Students, group 5 » est lu |
| **Commandes simples du README, en vrai, pendant l'oral du 15/12** : `tofu apply`, puis `tofu destroy`, sans `vm.sh` | ✅ `vm-martial` créée (Running, 1024 MiB, nœud `comp-opti-02`), puis supprimée (état vide, aucune VM restante) |
| Menu 13 (garde-fou) sur la VM d'un camarade | ✅ refus, VM non touchée |

## État laissé sur l'IaaS

- `vm-martial` est supprimée. Reste uniquement `vm-louis-brunet-lecomte`, qui n'appartient pas à ce test.
- L'image Ubuntu reste **en cache** dans le projet. C'est le fonctionnement normal d'Incus : le prochain déploiement est plus rapide, et Incus l'efface seul après quelques jours sans usage.
