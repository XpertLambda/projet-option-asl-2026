# Checklist J4 : extensions et mesures

Établie le 10/12/2026. Échéance du jalon : vendredi 22/01/2027 18:00. **Statut : mesures faites, jalon à valider par le
groupe ; le tag `J4` n'est pas posé.**

Critère du jalon : RTO et RPO mesurés pour plusieurs stratégies selon un protocole écrit à l'avance, plan de reprise
documenté.

## Critères
| Critère | Statut | Preuve |
|---------|--------|--------|
| Protocole écrit avant les mesures : quoi, comment, répétitions, conditions, analyse | Fait (25/11), modifications datées (09 et 10/12) | `docs/mesures/protocole.md` |
| S1 : Velero planifié à deux fréquences (15 min et 1 h) | Fait, mesuré | `docs/mesures/resultats.md`, `results/mesures.csv` |
| S2 : CronJob `pg_dump` vers MinIO et reprise avec `pg_restore` sur B | Fait, mesuré | `k8s/app/pgdump-cronjob.yaml`, `scripts/restore-s2.sh` |
| S3 : archivage continu des WAL (WAL-G) vers MinIO et reprise à l'instant le plus récent sur B | Fait, mesuré | `docs/adr/0006-archivage-wal.md`, `k8s/app/archivage-wal.sh`, `scripts/restore-s3.sh` |
| `scripts/measure.sh` (un essai) et `measure-all.sh` (la matrice) | Fait, essayés à blanc puis en réel | `docs/preuves/J4/essais/` |
| `scripts/analyse.py` : médiane, minimum, maximum, graphiques | Fait | `docs/mesures/resultats.md`, `rto.svg`, `rpo.svg` |
| Au moins 3 répétitions par condition, une chauffe écartée | Fait : 30 essais valides, 9 conditions x 3 | `results/mesures.csv` |
| Plan de reprise documenté : rôles, étapes, commandes, RTO et RPO attendus | Fait | `docs/plan-de-reprise.md` |
| Lecture des résultats et limites | Fait | `docs/mesures/lecture.md` |
| Extensions facultatives (verrouillage des objets, `backup` sur une seconde machine, chiffrement, restauration d'un seul namespace) | **Non faites** | - |

## Résultats
Voir `docs/mesures/lecture.md`. RTO de 14,6 à 19,3 s selon la stratégie ; RPO de 11 s (S3) à 1 792 s (S1 horaire),
égal au décalage du sinistre moins l'avance de la copie pour S1 et S2, à la phase plus 0,5 s pour S3.

## Réserves
- **Le protocole n'a pas été vu par l'enseignant avant les mesures** (décision du groupe du 09/12). S'il demande des
  changements, les essais concernés sont à refaire (environ 6 h de machine).
- **Le RTO de S3 est un minimum** (sauvegarde de base récente), et S2 et S3 ne restaurent que la base.
- **Série préliminaire écartée** : elle comptait le nettoyage de cluster-b dans le RTO (`docs/preuves/J4/serie-preliminaire/`).
- **5 essais invalides** (échanges de swap), refaits ; 0 essai incohérent.
- Base de 1 000 000 de lignes, un seul hôte, 3 répétitions : voir `docs/mesures/lecture.md`.
- Le README doit couvrir WAL-G, le bucket `pgbackups` et le cache d'images avant la reconstruction à l'aveugle du J5.
