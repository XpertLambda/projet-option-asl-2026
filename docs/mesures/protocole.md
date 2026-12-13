# Protocole de mesure du J4

Arrêté par le groupe le 25/11/2026, **avant toute mesure**. Toute modification est datée et justifiée en fin de
document. Les chiffres de calibration viennent de `calibration-2026-11-25.txt` : ce ne sont pas des mesures.

## 1. Questions
1. Quels RTO et RPO obtient-on avec S1, S2 et S3 pour la même base ?
2. Comment le RPO dépend-il du moment du sinistre par rapport à la dernière sauvegarde ?

## 2. Stratégies
| Série | Stratégie | Sauvegarde utilisée dans l'essai |
|-------|-----------|----------------------------------|
| S1-15 | Velero planifié, période de 15 min | `velero backup create --from-schedule app-15min` |
| S1-60 | Velero planifié, période d'une heure | idem |
| S2 | `pg_dump` en CronJob vers MinIO (période de 15 min) | `kubectl create job --from=cronjob/...` |
| S3 | Archivage continu des WAL avec WAL-G (ADR 0006), `archive_timeout = 60s` | sauvegarde de base en début d'essai |

La sauvegarde est **déclenchée par nous à un instant connu T_b**, planification en pause
(`velero schedule pause`). La période ne sert donc qu'à borner le décalage testé.

## 3. Décalage du sinistre
Décalage `d = t0 - T_b`, mesuré depuis le début de la sauvegarde.

| Série | Décalages | Essais |
|-------|-----------|--------|
| S1-15 | 1 min 30, 7 min 30, 13 min 30 | 3 par décalage, plus 1 chauffe |
| S1-60 | 30 min (milieu de la période) | 3 |
| S2 | 1 min 30, 13 min 30 | 3 par décalage, plus 1 chauffe |
| S3 | pas de décalage : sinistre 10, 30 et 50 s après la fermeture du segment de WAL qui suit la sauvegarde de base | 3 par instant, plus 1 chauffe |

Les décalages d'une série sont entrelacés (par exemple 1,5 ; 7,5 ; 13,5 ; puis de nouveau) pour que la dérive de
l'hôte ne se confonde pas avec le décalage. La chauffe est enregistrée et écartée de l'analyse.

Le plus petit décalage (90 s) laisse environ 20 s de marge : en calibration, la sauvegarde était visible depuis
cluster-b 70 s après T_b. Les lignes écrites pendant la copie du volume sont restaurées, le RPO attendu de S1
est donc `d` moins quelques secondes (7 s en calibration).

## 4. Données
**1 000 000 de lignes**, les mêmes pour S1, S2 et S3 : `make prefill ROWS=1000000`.

| Observé en calibration | Valeur |
|------------------------|--------|
| Durée du pré-remplissage | 41 s |
| Table et index ; base ; WAL | 85 Mo ; 93 Mo ; 208 Mo |
| Volume copié par Kopia | 339 Mo |
| Durée de la sauvegarde Velero | 11 s |
| CPU de cluster-a pendant la sauvegarde | moyenne 12 % (10 % avant), maximum 52 % |

## 5. Indicateurs
| Indicateur | Définition |
|------------|------------|
| RTO | t1 - t0 (`docs/architecture.md`, section 6) |
| Première écriture | première nouvelle ligne lue sur cluster-b - t0 (en plus du RTO) |
| RPO | dernier `ts` lu sur cluster-a avant t0 - `max(ts)` restauré |
| Sauvegarde | durée et taille de chaque sauvegarde |
| Charge | CPU de cluster-a pendant la sauvegarde (`vmstat -n 1`, de 5 s avant à 55 s après T_b) |
| Cohérence | `ok` ou `incoherent` (section 7) |
| Ids | `last_value` après restauration, à titre d'information |

## 6. Déroulement d'un essai
1. cluster-a détruit puis reconstruit (`make up`, avec le cache d'images : 124 s observées).
2. `make prefill ROWS=1000000`, puis `./scripts/verify.sh cluster-a` : `status=ok` exigé.
3. Planification en pause : `velero schedule pause app-15min` (S1).
4. Velero et node-agent de cluster-b redémarrés, pour vider le cache Kopia :
   `kubectl -n velero rollout restart deploy/velero ds/node-agent`, puis attente de `rollout status`.
5. T_b relevé, sauvegarde déclenchée, mesure de la charge.
6. Attente de la visibilité depuis cluster-b, puis de l'instant `T_b + d`.
7. `make disaster CONFIRM_DISASTER=yes`.
8. `./scripts/restore.sh <nom_de_la_sauvegarde>` (la sauvegarde est donnée explicitement).
9. Résultat ajouté à `results/mesures.csv` (`scripts/measure.sh` enchaîne ces étapes pour un essai, `scripts/measure-all.sh` pour toute la matrice).

Cette procédure (étapes 2 à 6 et 8) a été répétée à blanc le 25/11, cluster-a conservé.

## 7. Contrôle de cohérence
Critère **strict**, celui de `docs/architecture.md` section 6 (`scripts/verify.sh`) : au moins une ligne, aucun
`id` en double, `ts` croissant avec l'`id`, aucun écart de plus de 5 s, `max(ts)` <= t0. Un trou d'ids sans
ligne n'est pas une anomalie. cluster-a est reconstruit avant chaque essai, la table n'a donc pas d'historique.

## 8. Conditions
- Aucune autre charge sur l'hôte ; pas de swap en cours (`free -h`) ; `./infra/check-host.sh` sans `[KO]`
  (dont la synchronisation NTP).
- Même commit pour toute une série ; versions de `versions.yaml`.
- cluster-b et `backup` ne sont pas reconstruits pendant une série ; les images sont présentes sur cluster-b
  (aucun événement `Pulling`).
- L'hôte n'est ni redémarré ni mis en veille pendant une session.

## 9. Validité et analyse
- **Essai invalide** (refait, et noté avec sa raison) : condition de la section 8 non respectée, sauvegarde non
  visible depuis cluster-b avant t0, planification non mise en pause, contrôle de cohérence de cluster-a en échec
  avant la sauvegarde, écriture sur cluster-b avant la fin du contrôle.
- **Essai incohérent** : compté comme échec, conservé, exclu de la médiane du RTO.
- Aucun autre essai n'est retiré.
- Par série et par décalage : médiane, minimum et maximum de chaque indicateur (`scripts/analyse.py`, à écrire
  au J4), et comparaison du RPO mesuré avec le décalage.

## 10. Durée estimée
Part fixe d'un essai : environ 4 min (reconstruction 124 s, pré-remplissage 41 s, redémarrage de Velero sur B
et restauration environ 1 min 15), plus le décalage.

| Série | Durée estimée |
|-------|---------------|
| S1-15 (9 essais et 1 chauffe) | 1 h 50 |
| S1-60 (3 essais) | 1 h 40 |
| S2 (6 essais et 1 chauffe) | 1 h 15 |
| S3 (9 essais et 1 chauffe) | 55 min |
| **Total** | **30 essais, environ 5 h 50** (hors essais refaits) |

## 11. Responsables
Selon `docs/plan.md` : stratégies S1, S2, S3 : Amer EL JIBBAWE ; scripts de mesure et d'analyse : Ali TERRO ;
hôte et reconstruction : Ahmad SAAD.

## 12. Outillage (écrit le 09/12/2026)
S2 : `k8s/app/pgdump-cronjob.yaml`, `scripts/restore-s2.sh`. S3 : `k8s/app/archivage-wal.sh`, `k8s/app/reprise-wal.sh`,
`scripts/restore-s3.sh`. Communs : `infra/install-walg.sh`, `infra/install-minio-pg.sh`, `scripts/measure.sh`,
`scripts/measure-all.sh`, `scripts/analyse.py`. Résultats : `results/mesures.csv`, analyse dans `resultats.md`.

## Modifications
Datées, avec leur raison. Le texte ci-dessus est celui du 25/11 sauf les lignes modifiées par la première entrée.

**09/12/2026**
- **cluster-b nettoyé avant l'essai (23:15) : toute la série est refaite.** La suppression du namespace `app` laissé par
  l'essai précédent se faisait dans la reprise, donc dans la fenêtre chronométrée du RTO. Mesure : 15,9 s (S2, base de
  1 000 000 de lignes, écrivain en marche), plus de 30 s dans le pire cas ; en situation réelle cluster-b est propre.
  Ce coût gonflait le RTO de S1 (environ 35 s), de S2 (32 s dont 16 s de nettoyage, et un essai à 63,6 s) et de S3.
  `scripts/measure.sh` supprime désormais le namespace avant la reconstruction de cluster-a. Les 20 essais déjà faits
  (S1-15 complète, S2 jusqu'à la répétition 2) sont conservés dans `docs/preuves/J4/serie-preliminaire/` et ne sont
  pas utilisés dans l'analyse.
- **Attente du calme du swap (10/12, 01:35).** Des échanges passagers (`si` jusqu'à 156 pages) ont refusé 2 tentatives
  de l'essai S2 répétition 1 en quelques secondes : le noyau relit des pages inactives après chaque reconstruction de
  disques de VM. Le contrôle attend maintenant le calme jusqu'à 10 minutes avant d'invalider l'essai, et l'activité de
  swap de l'hôte pendant la fenêtre mesurée est enregistrée dans le journal de chaque essai (`*.hostvmstat`) pour audit :
  elle n'invalide pas l'essai. Les 9 premiers essais valides de la série n'ont pas cet enregistrement.
- **Seuil d'occupation du swap relevé à 1 Go (10/12, 00:45).** Pendant la série refaite, l'occupation est montée de 2 Mo à
  175 Mo en 5 heures (le noyau déplace des pages inactives pour agrandir son cache disque : 5 Go de mémoire
  disponibles, `si` et `so` à 0). Le critère qui compte reste l'absence d'activité de swap ; le seuil d'occupation
  de 256 Mo aurait bloqué la série sans raison valable.
- **Contrôle du swap (ajouté en cours de série, 20:55).** « Pas de swap en cours » est contrôlé sur l'activité : aucun
  échange (`si` et `so` de `vmstat` à 0 sur 4 s) et moins de 256 Mo occupés. Le contrôle initial exigeait 0 Mo occupé et
  a refusé 6 tentatives (2 essais de S1-15, répétitions 2 et 3) à cause de 2,8 Mo restés dans le swap, sans activité,
  alors que 9,5 Go de mémoire étaient disponibles. Ces 6 lignes `valide=non` restent dans `results/mesures.csv`.
- **Fichier des résultats.** Les mesures vont dans `results/mesures.csv`, pas dans `results/runs.csv` (qui reste le
  journal des démonstrations du J3). Colonnes : `essai`, `date`, `serie`, `decalage_prevu_s`, `repetition`, `chauffe`,
  `valide`, `raison`, `sauvegarde`, `decalage_mesure_s`, `t0`, `t1`, `rto_s`, `rto_ecriture_s`, `rpo_s`,
  `lignes_restaurees`, `duree_sauvegarde_s`, `taille_sauvegarde_octets`, `cpu_moyen_pct`, `cpu_max_pct`,
  `statut_coherence`, `last_value`, `commit`. Un essai invalide est une ligne `valide=non` avec sa raison, puis refait.
- **S3 : 3 répétitions par instant** (9 essais et une chauffe), et non un seul essai par instant : la règle de
  l'enseignant demande au moins 3 répétitions par condition.
- **Définitions.** Durée de la sauvegarde : du déclenchement à la fin, sur l'horloge de l'hôte. Taille : volume copié par
  Kopia (S1), taille du dump (S2), taille compressée de la sauvegarde de base (S3). RPO attendu : le décalage mesuré,
  moins quelques secondes (S1, S2) ; le temps écoulé depuis la fermeture du segment (S3).
- **S2.** Le CronJob est créé à chaque essai et suspendu ; le dump est envoyé à MinIO avec `wal-g st put` sans
  compression (le format `-Fc` est déjà compressé). La reprise déploie sur cluster-b une base vide, écrivain à 0
  réplique, puis restaure avec `pg_restore` : déploiement de PostgreSQL, téléchargement et restauration comptent dans le RTO.
- **S3.** `archive_mode`, `archive_command` (`wal-g wal-push`) et `archive_timeout = 60 s` sont actifs dès le
  déploiement (le pré-remplissage est donc archivé aussi). La sauvegarde de base (`wal-g backup-push`) est suivie de
  `pg_switch_wal()` : la fermeture de ce segment est la référence des phases. La reprise démarre PostgreSQL depuis
  `LATEST` puis rejoue tous les WAL archivés ; elle est terminée quand `pg_is_in_recovery()` est faux. Un préfixe
  S3 distinct par essai évite le chevauchement des noms de segments entre deux instances de cluster-a.
  **Limite :** la sauvegarde de base date de moins de 2 minutes au moment du sinistre, le volume de WAL à rejouer est
  donc minime : le RTO de S3 mesuré est un minimum, il croît avec l'âge de la sauvegarde de base.
- **Enseignant.** Le protocole n'a pas été vu par l'enseignant avant les mesures : le groupe a décidé le 09/12 de
  mesurer sans attendre. Si l'enseignant demande des changements, les essais concernés seront refaits.

**10/12/2026**
- **Série terminée.** Série finale du 09/12 23:13 au 10/12 04:56 (343 min, 35 lignes dont 30 valides et 5 invalides pour échanges
  de swap), plus le rattrapage d'un essai S2 jusqu'à 05:02. 0 essai incohérent. Résultats : `resultats.md` et `lecture.md`.
  Durée réelle proche de l'estimation de la section 10 (5 h 50), allongée par les incidents.

**13/12/2026 : avenant pour les extensions du J4 (écrit avant leur mise en oeuvre et leur mesure)**
- **Séries ajoutées**, mêmes règles que les séries principales (1 000 000 de lignes, cluster-a reconstruit avant chaque
  essai, critère strict, 3 répétitions et une chauffe écartée, essais invalides refaits, incohérents comptés comme échecs) :

  | Série | Scénario | Décalage | Question |
  |-------|----------|----------|----------|
  | `S1-NS` | sinistre logique : le namespace `app` est supprimé sur cluster-a (la VM reste) ; restauration Velero du seul namespace `app` (`--include-namespaces app`) sur cluster-a même | 90 s après T_b | temps de reprise sans reconstruire de cluster |
  | `S2-C` | S2 avec dumps chiffrés par WAL-G (libsodium) | 90 s après T_b | coût du chiffrement sur la sauvegarde et le RTO |
  | `S3-C` | S3 avec sauvegarde de base et WAL chiffrés | 30 s après la fermeture du segment | idem pour S3 |

- **S1-NS** : t0 est relevé juste avant `kubectl delete namespace app` (dernière écriture lue juste avant, en lecture
  seule) ; la suppression complète du namespace (volume compris) compte dans le RTO. Le contrôle de cohérence porte sur
  cluster-a. Comparaison : S1-15 à +90 s.
- **S2-C, S3-C** : clé de 32 octets générée une fois hors Git (`~/.config/projet/walg-chiffrement.env`), passée par le
  Secret `pg-s3`. Avant la série, contrôle que l'objet stocké est illisible sans la clé. Comparaison : S2 à +90 s et
  S3 à +30 s de la série principale.
- **Verrouillage des objets** (ADR 0007) : essai fonctionnel, sans mesure de RTO (même restauration que S1). Critères :
  sauvegarde terminée dans le bucket verrouillé, suppression définitive d'une version refusée pour l'utilisateur
  Velero et pour l'administrateur pendant la rétention, restauration sur cluster-b réussie.
- **Durée estimée** : 12 essais, environ 1 h 30.
