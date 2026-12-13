# Checklist J5 : reproductibilité

Établie le 13/12/2026. Échéance du jalon : vendredi 05/02/2027 18:00.

Critère du jalon : un membre qui n'a jamais monté la plateforme (Ali TERRO) détruit tout puis la reconstruit en
suivant **uniquement le README**, chronométré et filmé ; la démonstration `make demo` réussit à la fin.

**Statut : épreuve filmée d'Ali à faire.** Reconstruction de A à Z réussie le 13/12/2026 (non filmée), détail ci-dessous.

## Reconstruction de A à Z du 13/12/2026 (non filmée)
Lancée par Ali TERRO, en suivant le README, depuis un clone neuf du dépôt (commit `dff3a49`, clone du dépôt local car les
derniers commits n'étaient pas encore poussés). Journal complet : `reconstruction-a-z-2026-12-13.txt` ; essais à blanc :
`essais-a-blanc-2026-12-13.csv`. Hôte déjà préparé, secrets de `~/.config/projet/` et cache des images conservés.

| Étape | Durée | Résultat |
|-------|-------|----------|
| `make destroy-all CONFIRM_DESTROY_BACKUP=yes` | 2 s | 3 VM, réseau et pools supprimés |
| `./infra/check-host.sh` | 1 s | toutes les lignes `[OK]` |
| `make up` (depuis zéro, VM `backup` comprise) | 549 s | plateforme construite |
| `make status`, `make smoke` | 1 s, 59 s | sauvegarde de fumée visible depuis B |
| `make demo CONFIRM_DISASTER=yes` | 800 s (dont l'attente de la sauvegarde planifiée) | RTO 17,5 s, RPO 8 s, `status=ok`, essai 5 de `results/runs.csv` |
| `make up` (remise en état) | 267 s | cluster-a reconstruit |
| `make verrou`, `./scripts/test-verrou.sh` | 3 s, 47 s | 6 critères `ok` |
| Essais à blanc S1-15, S2, S3, S1-NS, S2-C, S3-C (20 000 lignes) | 350 à 570 s chacun | 6 valides et cohérents |
| `make up`, `./scripts/verify.sh cluster-a` | 214 s, 1 s | `status=ok` |
| **Total** | **72 min** | aucune étape hors du README, aucun échec |

Observation : l'essai à blanc S3 a donné un RTO de 60,6 s (PostgreSQL a attendu 51 s avant de commencer la
récupération, contre 9 à 10 s d'habitude) ; même phénomène le 10/12 (40,5 s), chaque fois au premier essai S3 après une
reconstruction. Cause non trouvée ; `scripts/restore-s3.sh` relève désormais la chronologie du pod après t1. Les 13
essais S3 et S3-C de la série mesurée vont de 14,1 à 15,2 s.

## Règles de l'épreuve
- Aucune aide orale ni commande hors du README ; une question posée est notée dans la grille, avec l'heure.
- Le chronomètre est visible à l'écran ; un autre membre filme (vidéo hors Git, nom noté ci-dessous).
- Hôte déjà préparé une fois (étape 0 et `infra/setup-host.sh`, sudo) : vérifié par `./infra/check-host.sh`.
- Un blocage de plus de 30 min : noter, appliquer la correction documentée ensuite, consigner l'écart.

## Étapes et durées attendues
| # | Étape (README) | Commande | Attendu | Durée attendue |
|---|----------------|----------|---------|----------------|
| 1 | Destruction totale | `make destroy-all CONFIRM_DESTROY_BACKUP=yes` | 3 VM et réseau supprimés (`virsh list --all` vide pour le projet) | moins d'1 min |
| 2 | Clone neuf | `git clone <url du dépôt> src` dans un dossier vide | dépôt au dernier commit de `main` | moins d'1 min |
| 3 | Hôte prêt | `./infra/check-host.sh` | toutes les lignes `[OK]` | quelques secondes |
| 4 | Plateforme | `make up` | `make up terminé en ... s` | 5 à 20 min selon le réseau |
| 5 | État | `make status`, `make smoke` | 3 VM, 2 nœuds `Ready`, emplacements `Available`, sauvegarde de fumée visible depuis B | 1 à 2 min |
| 6 | Démonstration | `make demo CONFIRM_DISASTER=yes` | `status=ok`, une ligne ajoutée à `results/runs.csv` | 15 à 20 min (attente de la sauvegarde planifiée) |
| 7 | Remise en état | `make up` | cluster-a reconstruit | 2 à 5 min |
| 8 | Extensions (facultatif) | `make verrou`, `./scripts/test-verrou.sh` | ligne `VERROU ...` tout à `ok` | 3 min |

## Grille de notes (à remplir pendant l'épreuve)
| Heure | Étape | Problème ou question | Contournement | Correction du README |
|-------|-------|----------------------|---------------|----------------------|
| | | | | |

## Résultat (à remplir)
| Élément | Valeur |
|---------|--------|
| Date, heure de début et de fin | |
| Durée totale | |
| Vidéo | |
| `make demo` : RTO, RPO, statut | |
| Problèmes rencontrés | |
