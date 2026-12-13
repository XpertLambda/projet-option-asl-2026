# Document d'architecture

Projet d'option ASL-IA 2026-2027, Sujet 8 : Sauvegarde et reprise après sinistre
Groupe : Ahmad SAAD, Amer EL JIBBAWE, Ali TERRO
Version raccourcie du 13/12/2026 (décision du groupe) ; version du J1 (06/11/2026) au tag `J1`.

## 1. Objectif
Une base PostgreSQL alimentée en continu tourne sur un cluster Kubernetes de production (cluster A), sauvegardé vers
un stockage objet hors du cluster. Au sinistre, A est détruit entièrement ; l'application et ses données sont
restaurées sur un second cluster (B). On mesure le **RTO** (temps entre le sinistre et le retour du service sur B) et
le **RPO** (données perdues, en temps : dernière écriture avant le sinistre moins dernière écriture restaurée).

## 2. Vue d'ensemble

```mermaid
flowchart TB
  subgraph HOST["Hôte physique : Ubuntu 24.04 LTS + KVM/libvirt"]
    subgraph NET["Réseau libvirt dr-net (NAT) 192.168.100.0/24"]
      subgraph A["VM cluster-a (192.168.100.10) : k3s"]
        PG[(PostgreSQL<br/>StatefulSet + PVC)]
        W[writer<br/>1 ligne / seconde]
        VA[Velero + node-agent]
        W --> PG
      end
      subgraph B["VM cluster-b (192.168.100.20) : k3s"]
        VB[Velero + node-agent]
        PGR[(PostgreSQL restauré)]
      end
      subgraph S["VM backup (192.168.100.30)"]
        M[(MinIO<br/>buckets velero et pgbackups)]
      end
    end
  end
  VA -- "sauvegarde planifiée (S3)" --> M
  M -- "restauration (S3, lecture seule)" --> VB
  VB --> PGR
```

Principe clé : **la cible de sauvegarde ne partage rien avec le cluster protégé** ; détruire `cluster-a` ne touche
ni aux sauvegardes ni à B.

## 3. Composants
| Composant | Choix | ADR |
|-----------|-------|-----|
| Hôte, virtualisation | Ubuntu 24.04 LTS, KVM/libvirt, VM créées par cloud-init | [0003](adr/0003-os-virtualisation.md) |
| Kubernetes | k3s, un nœud par cluster, sans traefik ni servicelb, stockage `local-path` | [0003](adr/0003-os-virtualisation.md) |
| Application | PostgreSQL en StatefulSet ; `writer` insère une ligne par seconde dans `events(id, ts)`, table témoin du RPO | - |
| Sauvegarde | Velero et plugin AWS vers MinIO ; A en lecture/écriture avec `Schedule`, B en **lecture seule** | [0001](adr/0001-outil-sauvegarde.md) |
| Copie des volumes | File System Backup (Kopia, dépôt chiffré, mot de passe identique sur A et B), hook `CHECKPOINT` | [0004](adr/0004-copie-volumes.md) |
| Stockage | MinIO sur la VM `backup`, bucket versionné, un utilisateur par bucket | [0002](adr/0002-stockage-sauvegardes.md) |
| Cache des images | Images de cluster-a gardées sur l'hôte, importées avant le démarrage de k3s | [0005](adr/0005-cache-images.md) |
| Archivage des WAL (S2, S3) | WAL-G vers le bucket `pgbackups` ; versions figées dans `versions.yaml` | [0006](adr/0006-archivage-wal.md) |

## 4. Réseau et adressage
Réseau libvirt `dr-net` 192.168.100.0/24 en NAT (passerelle .1) ; adresses fixées par réservation DHCP :
`cluster-a` .10 et `cluster-b` .20 (SSH, API k3s :6443), `backup` .30 (S3 :9000, console :9001).

## 5. Dimensionnement
| VM | vCPU | RAM | Disque |
|----|------|-----|--------|
| cluster-a, cluster-b | 2 chacune | 4 Go chacune | 30 Go chacune |
| backup | 1 | 2 Go | 20 Go système + 100 Go données |

Hôte : 4 threads, 15 Go de RAM, 428 Go de disque ; environ 5 Go de RAM restent à l'hôte (pas de swap pendant les
mesures). Les 5 vCPU dépassent les 4 threads : A et B ne travaillent presque jamais en même temps. Replis : A et B à
1 vCPU, B à 3 Go et `backup` à 1,5 Go.

## 6. Scénario de sinistre et de reprise
1. **Fonctionnement normal** : `writer` écrit ; Velero sauvegarde le namespace `app` vers MinIO selon le `Schedule`.
2. **Sinistre** (`make disaster`) : `max(ts)` est relevé sur A en lecture seule, puis t0, puis la VM `cluster-a` est
   détruite avec son disque (`virsh destroy`, `virsh undefine --remove-all-storage`).
3. **Reprise** (`make restore`) : sur B, Velero restaure la dernière sauvegarde planifiée terminée de l'instance détruite.
4. **Validation**, avant la première nouvelle écriture (écrivain à 0 réplique jusqu'à la fin du contrôle) : pods
   `Ready` et PostgreSQL répond ; `count(*)` > 0 ; aucun `id` en double ; `ts` croissant avec l'`id` ; aucun écart de
   plus de 5 s entre deux lignes consécutives ; `max(ts)` <= t0. Un trou d'ids sans ligne n'est pas une anomalie
   (`docs/preuves/J2/ecart-id-lignes.md`) : la continuité se juge sur `ts`.
5. **Calcul** :
   - **t0** : instant relevé juste avant `virsh destroy` ; la dernière écriture connue est le `max(ts)` lu juste avant ;
   - **t1** : instant où l'application répond sur B **et** où le contrôle a réussi, jamais avant ;
   - RTO = t1 - t0 ; RPO = `max(ts)` lu sur A avant t0 - `max(ts)` restauré ; la première nouvelle écriture sur B
     est aussi relevée, sans changer t1 ;
   - contrôle en échec : t1 non posé, essai « incohérent », compté comme échec, exclu de la médiane du RTO.

## 7. Stratégies mesurées (J4)
S1 : Velero planifié (15 min, 1 h), RPO jusqu'à la période. S2 : `pg_dump` en CronJob vers MinIO, RPO jusqu'à la
période. S3 : archivage continu des WAL (WAL-G) vers MinIO, RPO de l'ordre de `archive_timeout` (60 s).
Protocole (3 répétitions, médiane, minimum, maximum) : `docs/mesures/protocole.md` ; résultats :
`docs/mesures/resultats.md` ; plan de reprise : `docs/plan-de-reprise.md`.

## 8. Sécurité minimale
Aucun secret dans Git (identifiants et kubeconfig générés dans `~/.config/projet/` et `~/.kube/`) ; un utilisateur
MinIO par bucket, limité à ce bucket ; cluster B en lecture seule sur les sauvegardes de Velero.

## 9. Reproductibilité
Plateforme créée par `make up`, détruite par `make destroy` (`make destroy-all` pour `backup`). Le J5 vérifie qu'un
membre qui ne l'a jamais montée la reconstruit avec le README seul.

## 10. Limites connues
Un seul hôte physique (sa perte ou celle de `backup` emporte les sauvegardes ; le sinistre est simulé sur les VM) ;
clusters à un nœud ; MinIO Community Edition n'est plus maintenu en amont (ADR 0002, risque R3).
