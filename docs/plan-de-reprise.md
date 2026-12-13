# Plan de reprise après sinistre

Application protégée : PostgreSQL et son écrivain, namespace `app` de cluster-a. Cible de reprise : cluster-b.
Les sauvegardes sont sur la VM `backup` (MinIO), hors des deux clusters. Les temps attendus viennent des mesures du
J4 (`docs/mesures/resultats.md`) ; ils valent pour la base du protocole (1 000 000 de lignes) sur la plateforme du projet.

## 1. Quand déclencher
Le sinistre est déclaré quand cluster-a ne répond plus et ne peut pas être réparé sur place dans le délai toléré :
VM détruite, disque perdu, nœud k3s irrécupérable. Une panne de PostgreSQL seule se traite sur cluster-a.
Avant toute reprise : `velero --kubeconfig ~/.kube/cluster-b.yaml backup get` (ou `wal-g st ls` pour S2 et S3) doit
montrer des sauvegardes récentes. Si la VM `backup` est perdue, les sauvegardes le sont aussi (limite connue, section 7).

## 2. Rôles
| Rôle | Qui | Fait |
|------|-----|------|
| Décideur | un membre du groupe, présent | déclare le sinistre, choisit la stratégie, déclare le service rétabli |
| Exécutant | Amer EL JIBBAWE (sauvegardes) | lance la reprise sur cluster-b |
| Contrôleur | Ali TERRO (application) | lit le contrôle de cohérence, vérifie l'application |
| Infrastructure | Ahmad SAAD | hôte, VM, reconstruction de cluster-a après la reprise |

## 3. Choisir la stratégie
| Stratégie | Perte de données maximale (RPO) | Temps de reprise (RTO) | À choisir quand |
|-----------|----------------------------------|------------------------|-----------------|
| S1 Velero planifié | période de sauvegarde (15 min, 1 h) : mesuré 81 s pour un sinistre 90 s après la sauvegarde, 1 792 s pour 1 800 s | 18 à 19 s | on veut aussi les ressources Kubernetes, sans configuration de PostgreSQL |
| S2 `pg_dump` | période du CronJob (15 min) : mesuré 89 s pour 90 s, 810 s pour 810 s | 16 s | la sauvegarde logique suffit, base de taille modeste |
| S3 WAL-G | `archive_timeout` (60 s) : mesuré 11, 31 et 51 s pour 10, 30 et 50 s | 15 s (minimum, voir section 6) | la perte tolérée est de l'ordre de la minute |
Sans choix explicite : **S1**, qui est la stratégie en place sur la plateforme (`make up` crée la planification).

## 4. Procédure
Les commandes se lancent depuis `~/projet_option/src`. Les scripts `restore*.sh` lisent `~/.cache/projet/last-disaster.env`
(écrit par `make disaster`) pour t0 et la dernière écriture ; en situation réelle, sans ce fichier, utiliser les
commandes manuelles.

### S1, Velero
1. Choisir la dernière sauvegarde terminée : `velero --kubeconfig ~/.kube/cluster-b.yaml backup get -l velero.io/schedule-name=app-15min`.
2. Exercice : `make restore`. Réel :
   `velero --kubeconfig ~/.kube/cluster-b.yaml restore create --from-backup <nom> --resource-modifier-configmap restore-writer-zero --wait`
   (l'écrivain est restauré à 0 réplique ; `kubectl apply -f k8s/velero/restore-modifier.yaml` d'abord si la règle est absente).
3. Contrôler (section 5), puis `kubectl --kubeconfig ~/.kube/cluster-b.yaml -n app scale deployment/writer --replicas=1`.

### S2, pg_dump
1. Choisir le dernier dump : `wal-g st ls dumps` (variables de `pg-s3`, voir `k8s/app/pg-s3-secret.sh`).
2. Exercice ou réel : `./scripts/restore-s2.sh <nom_du_dump> <préfixe>` ; manuel : `PG_REPLICAS=1 WRITER_REPLICAS=0
   ./k8s/app/deploy.sh cluster-b`, `./k8s/app/pg-s3-secret.sh cluster-b <préfixe>`, puis le Job `k8s/app/pgrestore-job.yaml`
   (`@DUMP@` = nom du dump).
3. Contrôler (section 5), écrivain à 1 réplique.

### S3, WAL-G
1. Préfixe de l'archive : celui du Secret `pg-s3` de cluster-a (`s3://pgbackups/<préfixe>`).
2. `./scripts/restore-s3.sh <préfixe>` ; manuel : `PG_REPLICAS=0 WRITER_REPLICAS=0 ./k8s/app/deploy.sh cluster-b`,
   `./k8s/app/pg-s3-secret.sh cluster-b <préfixe>`, `./k8s/app/reprise-wal.sh cluster-b`, puis attendre
   `SELECT pg_is_in_recovery()` = `f`.
3. Contrôler (section 5), écrivain à 1 réplique.

### Namespace `app` supprimé, cluster-a intact (sinistre logique)
1. Pas de reprise sur cluster-b : restaurer le seul namespace sur cluster-a.
2. `./scripts/restore-namespace.sh [<sauvegarde>]` ; manuel : `velero --kubeconfig ~/.kube/cluster-a.yaml restore create
   --from-backup <nom> --include-namespaces app --resource-modifier-configmap restore-writer-zero --wait`.
3. Contrôler sur cluster-a (`./scripts/verify.sh cluster-a --t0 <t0>`), écrivain à 1 réplique.

### Sauvegardes verrouillées et chiffrées (extensions)
- Si les sauvegardes du bucket `velero` ont été effacées : restaurer depuis l'emplacement `verrou` (bucket
  `velero-verrou`, ADR 0007), même procédure que S1 avec une sauvegarde de cet emplacement. Les versions supprimées
  restent stockées pendant la rétention : l'administrateur MinIO peut retirer les marqueurs de suppression.
- Sauvegardes S2 ou S3 chiffrées : `CHIFFREMENT=oui ./k8s/app/pg-s3-secret.sh cluster-b <préfixe>` avant la reprise.
  Sans la clé (`~/.config/projet/walg-chiffrement.env`), ces sauvegardes sont perdues.

## 5. Contrôle avant de rouvrir le service
`./scripts/verify.sh cluster-b --t0 <secondes epoch du sinistre>` : au moins une ligne, aucun `id` en double, `ts`
croissant avec l'`id`, aucun écart de plus de 5 s, aucune ligne postérieure au sinistre. Si le contrôle échoue : ne
pas remettre l'écrivain en route, essayer la sauvegarde précédente. Un trou d'ids sans ligne est normal après S1 et S3.
Le service est rétabli quand le contrôle réussit et que l'écrivain a écrit une nouvelle ligne.

## 6. Temps attendus (mesures du J4)
Médianes de 3 essais par condition, base de 1 000 000 de lignes (`docs/mesures/resultats.md`, `docs/mesures/lecture.md`) :

| Stratégie | RTO (s) | Première écriture sur cluster-b (s) | RPO mesuré |
|-----------|---------|--------------------------------------|------------|
| S1 Velero, 15 min | 18,6 à 19,3 | environ 20 | décalage moins 9,5 s |
| S1 Velero, 1 h | 18,2 | environ 20 | décalage moins 8,5 s |
| S2 `pg_dump` | 15,8 à 16,3 | environ 17,5 | décalage moins 0,5 à 1,4 s |
| S3 WAL-G | 14,6 à 14,8 | environ 16 | phase plus 0,5 s |
| Namespace seul sur A (S1-NS) | 35,2 (dont environ 16 s de suppression du namespace) | environ 37 | décalage moins 9,5 s |
| S2 et S3 chiffrés | 16,3 et 14,9 | environ 18 et 16 | comme sans chiffrement |

Perte moyenne attendue pour un sinistre à un instant quelconque : la moitié de la période (7,5 min pour S1 à 15 min,
30 min pour S1 horaire, 30 s pour S3). **Le RTO de S3 est un minimum** : il croît avec l'âge de la sauvegarde de base
(WAL à rejouer). S2 et S3 ne restaurent que la base ; les ressources Kubernetes sont redéployées par `k8s/app/deploy.sh`.

## 7. Après la reprise et limites
- Reconstruire cluster-a : `./infra/destroy-vm.sh cluster-a && make up`. Pour la prochaine sauvegarde, relancer l'outil
  de la stratégie sur la nouvelle instance (S2 : CronJob ; S3 : `k8s/app/archivage-wal.sh` après `pg-s3-secret.sh`).
- La reprise sur cluster-b ne protège plus rien tant que cluster-a n'est pas reconstruit : cluster-b est alors la
  seule instance.
- **Un seul hôte** : la perte de la machine physique ou de la VM `backup` emporte les sauvegardes. Extensions possibles :
  VM `backup` sur une seconde machine, verrouillage des objets (immuabilité).
- Les secrets générés (`~/.config/projet/`) doivent être copiés hors de l'hôte : sans eux les sauvegardes sont illisibles
  (risque R13).
- Reconstruction de la plateforme : `README.md`, section « Reconstruction de A à Z ».

## 8. Exercice
`make demo CONFIRM_DISASTER=yes` joue S1 de bout en bout (15 minutes d'attente au plus de la première sauvegarde).
Les trois stratégies sont jouées par `scripts/measure.sh`. Exercice conseillé après chaque changement de version.
