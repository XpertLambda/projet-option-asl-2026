# Résultats des mesures du J4

Produit par `scripts/analyse.py` à partir de `results/mesures.csv` : 35 lignes, dont 3 chauffes écartées. Protocole : `protocole.md`. Les essais incohérents sont comptés comme des échecs et exclus des médianes ; les essais invalides ont été refaits.

Valeurs : médiane, puis minimum et maximum entre parenthèses. Durées en secondes, tailles en Mo.

## RTO et RPO

| Série | Décalage (s) | Essais | Échecs de cohérence | Essais invalides refaits | RTO (s) | 1re écriture sur B (s) | RPO (s) | RPO moins décalage (s) |
|-------|--------------|--------|---------------------|--------------------------|---------|------------------------|---------|------------------------|
| S1, Velero toutes les 15 min | 90 | 3 | 0 | 0 | 18,9 (18,8 à 21,7) | 20,3 (20,2 à 30,5) | 81,0 (81,0 à 82,0) | -9,5 (-9,5 à -8,5) |
| S1, Velero toutes les 15 min | 450 | 3 | 0 | 0 | 18,6 (18,3 à 20,6) | 20,0 (19,6 à 22,0) | 441,0 (441,0 à 441,0) | -9,5 (-9,5 à -9,4) |
| S1, Velero toutes les 15 min | 810 | 3 | 0 | 0 | 19,3 (17,4 à 19,3) | 20,6 (18,7 à 20,7) | 801,0 (801,0 à 802,0) | -9,5 (-9,5 à -8,5) |
| S1, Velero toutes les heures | 1800 | 3 | 0 | 0 | 18,2 (18,2 à 19,3) | 19,6 (19,5 à 20,7) | 1792,0 (1791,0 à 1792,0) | -8,5 (-9,5 à -8,5) |
| S2, pg_dump | 90 | 3 | 0 | 3 | 15,8 (14,6 à 16,0) | 17,3 (16,2 à 17,5) | 89,0 (89,0 à 90,0) | -1,4 (-1,5 à -0,5) |
| S2, pg_dump | 810 | 3 | 0 | 2 | 16,3 (16,1 à 16,5) | 17,8 (17,6 à 18,1) | 810,0 (803,0 à 810,0) | -0,5 (-7,4 à -0,5) |
| S3, WAL-G | 10 | 3 | 0 | 0 | 14,6 (14,4 à 14,8) | 16,0 (15,9 à 16,3) | 11,0 | 0,6 (0,6 à 0,6) |
| S3, WAL-G | 30 | 3 | 0 | 0 | 14,8 (14,5 à 14,8) | 16,2 (15,9 à 16,2) | 31,0 | 0,5 (0,5 à 0,6) |
| S3, WAL-G | 50 | 3 | 0 | 0 | 14,8 (14,1 à 15,2) | 16,2 (15,5 à 16,5) | 51,0 | 0,6 (0,5 à 0,6) |

## Sauvegarde et charge

| Série | Décalage (s) | Durée de la sauvegarde (s) | Taille (Mo) | CPU maximal de cluster-a (%) | Lignes restaurées |
|-------|--------------|----------------------------|-------------|------------------------------|-------------------|
| S1, Velero toutes les 15 min | 90 | 11,6 (11,5 à 16,7) | 339 (339 à 339) | 70 (68 à 71) | 1000029 (1000028 à 1000029) |
| S1, Velero toutes les 15 min | 450 | 16,5 (11,6 à 16,8) | 339 (339 à 339) | 74 (69 à 82) | 1000030 (1000029 à 1000030) |
| S1, Velero toutes les 15 min | 810 | 16,6 (11,5 à 16,6) | 339 (339 à 339) | 69 (67 à 71) | 1000029 (1000028 à 1000029) |
| S1, Velero toutes les heures | 1800 | 11,6 (11,6 à 11,7) | 339 (339 à 339) | 67 (64 à 69) | 1000028 (1000028 à 1000029) |
| S2, pg_dump | 90 | 5,2 (4,9 à 5,2) | 5 (5 à 5) | 73 (62 à 79) | 1000017 |
| S2, pg_dump | 810 | 5,0 (4,8 à 12,0) | 5 (5 à 5) | 62 (62 à 78) | 1000017 (1000017 à 1000039) |
| S3, WAL-G | 10 | 2,3 (2,3 à 2,4) | 38 (38 à 38) | 61 (59 à 66) | 1000020 (1000019 à 1000020) |
| S3, WAL-G | 30 | 2,3 (2,3 à 2,3) | 38 (38 à 38) | 59 (55 à 62) | 1000020 |
| S3, WAL-G | 50 | 2,5 (2,5 à 2,5) | 38 (38 à 38) | 64 (64 à 66) | 1000020 |

![RTO par série et par décalage](rto.svg)

![RPO par série et par décalage](rpo.svg)
