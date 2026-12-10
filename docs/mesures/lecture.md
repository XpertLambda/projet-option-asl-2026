# Lecture des résultats du J4

Mesures du 09/12/2026 23:13 au 10/12/2026 04:56 (343 min), 30 essais valides, aucun incohérent, protocole `protocole.md`.
Chiffres complets : `resultats.md`, graphiques `rto.svg` et `rpo.svg`, données `results/mesures.csv`, journaux de chaque
essai dans `docs/preuves/J4/essais/`. Base de 1 000 000 de lignes, 3 répétitions par condition, médianes.

## Résumé
| Stratégie | RTO | RPO | Volume sauvegardé | Durée de la sauvegarde |
|-----------|-----|-----|-------------------|------------------------|
| S1 Velero, toutes les 15 min | 18,6 à 19,3 s | décalage moins 9,5 s : 81 s, 441 s, 801 s | 339 Mo | 11,6 à 16,6 s |
| S1 Velero, toutes les heures | 18,2 s | 1 792 s (décalage de 1 800 s) | 339 Mo | 11,6 s |
| S2 `pg_dump` | 15,8 à 16,3 s | décalage moins 0,5 à 1,4 s : 89 s, 810 s | 5 Mo | 5 s |
| S3 WAL-G | 14,6 à 14,8 s | phase plus 0,5 s : 11 s, 31 s, 51 s | 38 Mo (sauvegarde de base) | 2,3 à 2,5 s |

## Ce que les mesures montrent
1. **Le RTO ne dépend ni du moment du sinistre ni, ici, beaucoup de la stratégie** : de 14,6 s (S3) à 19,3 s (S1), soit
   quelques secondes d'écart sur des reprises de 15 à 20 s. Le temps est dominé par le démarrage de PostgreSQL sur
   cluster-b, la vérification et la remise en route de l'écrivain, communs aux trois stratégies. La première nouvelle
   écriture suit t1 de 1,4 à 1,5 s (médianes).
2. **Le RPO est borné par le principe de chaque stratégie** : le temps écoulé depuis la dernière copie.
   S1 : décalage moins 9,5 s, constant : la copie du volume part environ 9,5 s après le déclenchement de la sauvegarde
   (hook `CHECKPOINT`, démarrage de la copie). S2 : décalage moins 0,5 à 1,4 s, la photographie de `pg_dump` est prise
   au début du Job. S3 : phase plus 0,5 s, la dernière donnée restaurée est celle du dernier segment de WAL fermé.
3. **S3 réduit le RPO d'un à deux ordres de grandeur sans coûter de RTO** : 11 à 51 s contre 81 à 801 s pour S1 à
   15 minutes, pour un RTO de 14,7 s contre 18,9 s. Son plafond théorique est `archive_timeout` (60 s). Pour un sinistre
   à un instant quelconque, la perte moyenne attendue est la moitié de la période : environ 7,5 min (S1 à 15 min),
   30 min (S1 horaire), 30 s (S3).
4. **Écarts d'ids après restauration** : 24 à 26 ids sans ligne pour S1, 30 à 31 pour S3 (journalisation de la séquence,
   `docs/preuves/J3/ecart-id-lignes-avec-hook.md`), aucun pour S2 (le dump restitue la valeur réelle de la séquence).
   Aucune ligne n'est perdue : la continuité se juge sur `ts`.
5. **Coût de la sauvegarde** : S1 copie 339 Mo (volume complet, dont le WAL) en 12 à 17 s ; S2 5 Mo en 5 s ; S3 38 Mo en
   2,4 s. Le pic de CPU de cluster-a (55 à 82 % selon les essais) est du même ordre pour les trois : il inclut la fin du pré-remplissage
   et l'activité de PostgreSQL qui suit, il ne discrimine donc pas les stratégies.

## Ce que les mesures ne montrent pas
- **S3 : le RTO est un minimum.** La sauvegarde de base date de moins de deux minutes : presque aucun WAL à rejouer. Avec
  une sauvegarde de base d'une heure, le rejeu s'ajoute au RTO. S2 et S3 ne restaurent pas les ressources Kubernetes
  (manifestes, secrets), seulement la base : le déploiement de PostgreSQL sur cluster-b est refait par script.
- **Petite base** : 1 000 000 de lignes (table et index 85 Mo). Les durées de copie, de `pg_restore` et de rejeu croissent
  avec la taille ; les ordres de grandeur ne se transposent pas à une base de plusieurs Go.
- **Trois répétitions** : les minimums et maximums sont donnés, pas d'intervalle de confiance. Les écarts de quelques
  secondes entre stratégies sont à lire avec prudence. Un seul hôte, un seul poste de reprise, réseau local rapide.
- **Conditions favorables à la reprise** : images PostgreSQL et Velero déjà présentes sur cluster-b, cache Kopia vidé avant
  chaque essai S1 (le plus défavorable pour S1), cluster-b propre avant chaque essai.
- **Le protocole n'a pas été vu par l'enseignant avant les mesures** (décision du groupe du 09/12).

## Incidents et corrections en cours de série
| Quand | Constat | Traitement |
|-------|---------|------------|
| 09/12 | Phases de S3 faussées par une attente de 60 s sur l'échantillonnage CPU | corrigé avant la série, vérifié à blanc |
| 09/12 19:43 | La série s'arrêtait après un essai (l'entrée standard des essais vidait la liste) | descripteur dédié, reprise sans perte |
| 09/12 20:53 | 6 tentatives (2 essais, première série) refusées pour 2,8 Mo de swap résiduel, sans activité | contrôle sur l'activité, seuil d'occupation puis relevé à 1 Go |
| 09/12 23:12 | **Le nettoyage de cluster-b était dans le RTO** (15,9 s mesurées, jusqu'à 63,6 s de RTO pour un essai) | cluster-b nettoyé avant l'essai ; série refaite, première série conservée dans `docs/preuves/J4/serie-preliminaire/` |
| 10/12 01:26 | 5 tentatives refusées pour échanges de swap passagers (`si` jusqu'à 156 pages) | attente du calme jusqu'à 10 min, activité de l'hôte enregistrée |
| 10/12 05:02 | 1 essai S2 abandonné pendant l'incident précédent | rejoué en fin de série |

La première série (RTO de S1 environ 35 s, S2 environ 32 s) n'est pas utilisée : elle comptait le nettoyage de cluster-b.
Elle montre ce que ce nettoyage coûte : 15 à 17 s de RTO.
