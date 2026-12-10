# 5. Mesures du J4

Protocole : [`../mesures/protocole.md`](../mesures/protocole.md), arrêté le 25/11/2026 avant toute mesure.
Résultats : [`../mesures/resultats.md`](../mesures/resultats.md) ; lecture : [`../mesures/lecture.md`](../mesures/lecture.md).

## Ce qui est comparé
Trois stratégies de sauvegarde de la même base (1 000 000 de lignes), reprise sur cluster-b après destruction de cluster-a :

| Stratégie | Principe | Reprise |
|-----------|----------|---------|
| S1 | Velero planifié (15 min et 1 h), copie du volume par Kopia | restauration du namespace |
| S2 | `pg_dump` en CronJob vers MinIO | déploiement d'une base vide, `pg_restore` |
| S3 | archivage continu des WAL avec WAL-G (`archive_timeout` 60 s) | sauvegarde de base et rejeu des WAL |

Le sinistre est déclenché à un instant connu après la sauvegarde (décalage de 90 s à 30 min), pour que le RPO ne soit
pas toujours le meilleur cas. 3 répétitions par condition, une chauffe écartée, cluster-a reconstruit avant chaque essai.

## Résultats
| Stratégie | RTO médian | RPO |
|-----------|------------|-----|
| S1, 15 min | 18,6 à 19,3 s | décalage moins 9,5 s (81 s à 801 s) |
| S1, 1 h | 18,2 s | 1 792 s pour 1 800 s |
| S2 | 15,8 à 16,3 s | décalage moins 0,5 à 1,4 s |
| S3 | 14,6 à 14,8 s | 11, 31, 51 s pour des phases de 10, 30, 50 s |

![RTO](../mesures/rto.svg)

![RPO, échelle logarithmique](../mesures/rpo.svg)

## Lecture
- Le RTO est du même ordre pour les trois stratégies (15 à 19 s) et ne dépend pas du moment du sinistre : il est
  dominé par le démarrage de PostgreSQL et le contrôle de cohérence.
- Le RPO sépare les stratégies : il suit la période de sauvegarde pour S1 et S2, et reste sous la minute pour S3.
- Limites : base de 1 000 000 de lignes seulement, RTO de S3 minimal (sauvegarde de base récente), 3 répétitions, un seul
  hôte, protocole non vu par l'enseignant avant les mesures.

## Ce que les essais ont appris sur la méthode
La première série comptait dans le RTO la suppression de l'application laissée sur cluster-b par l'essai précédent
(15,9 s mesurées). Elle a été refaite entièrement après correction ; la première série est conservée dans
`docs/preuves/J4/serie-preliminaire/`.
