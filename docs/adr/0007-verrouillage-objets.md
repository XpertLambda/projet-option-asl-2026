# ADR 0007 : Verrouillage des objets des sauvegardes (extension du J4)

- Statut : accepté
- Date : 2026-12-13
- Décideurs : Ahmad SAAD, Amer EL JIBBAWE, Ali TERRO

## Contexte
Le bucket `velero` est versionné (ADR 0002), mais l'utilisateur Velero, ou quiconque obtient ses identifiants ou
ceux de l'administrateur MinIO, peut supprimer définitivement toutes les versions : un attaquant qui chiffre ou efface
les données de production peut aussi effacer les sauvegardes. L'extension « verrouillage des objets » demandée au J4
rend les sauvegardes non modifiables pendant une durée fixée.

## Options étudiées
| Option | Protection | Coût |
|--------|------------|------|
| **Object lock MinIO, mode COMPLIANCE, nouveau bucket** | Aucune version supprimable avant la fin de la rétention, même par l'administrateur | Bucket à créer (le verrouillage ne s'active qu'à la création) ; espace occupé pendant toute la rétention |
| Object lock, mode GOVERNANCE | Suppression possible avec la permission `s3:BypassGovernanceRetention` (administrateur) | Ne protège pas contre des identifiants administrateur volés |
| Versionnage seul (état actuel) | Retour à une version précédente possible | Suppression définitive des versions possible |
| Copie vers un second stockage hors ligne | Bonne, si le second stockage est séparé | Pas de seconde machine dans le projet |

## Décision
Bucket **`velero-verrou`** créé avec verrouillage des objets, rétention par défaut **COMPLIANCE, 3 jours**, égale
au TTL des sauvegardes planifiées (72 h). Second emplacement Velero `verrou` (lecture/écriture sur cluster-a, lecture
seule sur cluster-b) ; le bucket `velero` et l'emplacement `default` ne changent pas, pour que les mesures de S1
restent comparables. Mise en oeuvre : `make verrou` (`infra/install-minio-verrou.sh`, `k8s/velero/bsl-verrou.sh`) ;
essai : `scripts/test-verrou.sh`.

## Comportement attendu avec Velero
- Une suppression simple (Velero à l'expiration du TTL, maintenance de Kopia) pose un marqueur de suppression : elle
  réussit, mais la version verrouillée reste stockée et récupérable par l'administrateur jusqu'à la fin de la rétention.
- Une suppression définitive d'une version (`--version-id`) est refusée pendant la rétention, pour tous.

## Alternative et plan B
- GOVERNANCE si une sauvegarde doit pouvoir être supprimée en urgence (espace disque).
- Si Velero ou Kopia échouent sur un bucket verrouillé : verrouiller seulement les métadonnées Velero (sans les
  volumes) et le noter comme limite ; ou copier régulièrement le bucket `velero` vers `velero-verrou` avec `mc mirror`.

## Conséquences
- L'espace disque de `backup` doit couvrir 3 jours de sauvegardes, versions supprimées comprises (100 Go de données).
- Le verrouillage ne protège pas contre la perte de la VM `backup` ou de l'hôte (un seul hôte, limite connue).
- Une rétention COMPLIANCE ne se raccourcit pas : la valeur de 3 jours est un choix pour la plateforme d'essai.
