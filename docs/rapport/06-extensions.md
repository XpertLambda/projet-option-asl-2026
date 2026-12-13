# 6. Extensions du J4

Choisies par le groupe le 13/12/2026 parmi les extensions proposées : verrouillage des objets, chiffrement des
sauvegardes, restauration d'un seul namespace. Le placement de `backup` sur une seconde machine n'est pas fait (pas
de seconde machine). Protocole : avenant du 13/12 à [`../mesures/protocole.md`](../mesures/protocole.md), écrit
avant les essais ; résultats dans [`../mesures/resultats.md`](../mesures/resultats.md).

## Verrouillage des objets (ADR 0007)
Bucket `velero-verrou` créé avec verrouillage des objets, rétention COMPLIANCE de 3 jours (égale au TTL des
sauvegardes), second emplacement Velero `verrou` (lecture/écriture sur A, lecture seule sur B). Essai fonctionnel
(`scripts/test-verrou.sh`, preuve `../preuves/J4/verrou-2026-12-13.txt`) :

| Critère | Résultat |
|---------|----------|
| Sauvegarde vers le bucket verrouillé | terminée (`Completed`) |
| Visible depuis cluster-b | oui |
| Suppression définitive d'une version par l'utilisateur Velero | refusée (« WORM protected ») |
| Même suppression par l'administrateur MinIO | refusée |
| Suppression de la sauvegarde par Velero | marqueurs de suppression seulement, 10 versions toujours stockées |
| Restauration sur cluster-b depuis cette sauvegarde | réussie, contrôle de cohérence `ok` |

Premier passage jugé incohérent : cluster-a sortait d'un essai S1-NS et sa table contenait déjà un écart de plus de
5 s ; le test vérifie désormais cluster-a avant de commencer (même garde-fou que `make demo`).

## Chiffrement des sauvegardes de S2 et S3
Clé libsodium de WAL-G générée hors Git, passée par le Secret `pg-s3` (`CHIFFREMENT=oui`). Chaque essai vérifie, hors
de la fenêtre chronométrée, que l'objet stocké est illisible sans la clé et lisible avec : en-tête stocké aléatoire,
en-tête déchiffré `PGDM` (dump) ou trame lz4 (WAL).

| Série | RTO médian (min à max) | RPO médian | Durée de sauvegarde |
|-------|------------------------|------------|---------------------|
| S2 à +90 s | 15,8 s (14,6 à 16,0) | 89 s | 5,2 s |
| S2 chiffré à +90 s | 16,3 s (14,7 à 17,7) | 89 s | 3,2 s |
| S3 à +30 s | 14,8 s (14,5 à 14,8) | 31 s | 2,3 s |
| S3 chiffré à +30 s | 14,9 s (14,2 à 15,2) | 30 s | 2,7 s |

**Lecture :** le chiffrement n'a pas de coût mesurable sur cette base (écarts dans la dispersion de 3 essais). Le
risque change : la clé devient indispensable (perdue, les sauvegardes chiffrées le sont aussi).

## Restauration d'un seul namespace (S1-NS)
Sinistre logique : le namespace `app` est supprimé sur cluster-a (volume compris), la VM reste. Restauration Velero du
seul namespace `app` (`--include-namespaces app`) sur cluster-a même (`scripts/restore-namespace.sh`).

| Série | RTO médian (min à max) | RPO médian |
|-------|------------------------|------------|
| S1 à +90 s, reprise sur B | 18,9 s (18,8 à 21,7) | 81 s |
| S1-NS à +90 s, reprise sur A | 35,2 s (35,0 à 55,0) | 81 s |

**Lecture :** plus lent que la reprise complète sur B, parce que la suppression du namespace et de son volume (environ
16 s) fait partie du sinistre et compte dans le RTO. Un essai à 55 s : sauvegarde elle-même lente (visible depuis B en
60 s au lieu de 28 s), Velero de cluster-a occupé par la synchronisation de 296 sauvegardes anciennes ; cause probable,
non démontrée.

**Défaut trouvé et corrigé :** sur un cluster-a neuf, la première synchronisation de Velero avec le bucket (sauvegardes
des instances précédentes) supprimait comme « orpheline » la sauvegarde de l'essai, terminée pendant ce passage : les
trois tentatives de la première chauffe ont échoué. L'essai attend désormais deux synchronisations complètes avant la
sauvegarde. La série principale n'était pas touchée (ses reprises lisent la sauvegarde sur cluster-b).

## Limites
- 3 répétitions, une base de 93 Mo, un seul hôte, comme la série principale.
- Le verrouillage ne protège pas contre la perte de la VM `backup` ou de l'hôte.
