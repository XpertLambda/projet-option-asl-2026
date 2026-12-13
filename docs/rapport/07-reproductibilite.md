# 7. Reproductibilité (J5)

Critère : un membre qui n'a jamais monté la plateforme la détruit entièrement puis la reconstruit en suivant
uniquement le README, chronométré et filmé. Checklist : [`../preuves/J5/checklist.md`](../preuves/J5/checklist.md).

## Reconstruction de A à Z du 13/12/2026 (répétition, non filmée)
Depuis un clone neuf, après `make destroy-all` (VM `backup` et sauvegardes comprises), en suivant le README :

| Étape | Durée |
|-------|-------|
| Destruction totale | 2 s |
| `make up` depuis zéro | 9 min 9 s |
| `make smoke` | 59 s |
| `make demo` (attente de la sauvegarde planifiée comprise) | 13 min 20 s, RTO 17,5 s, RPO 8 s, cohérent |
| Extensions et un essai à blanc par stratégie | 46 min |
| **Total** | **72 min, aucun échec, aucune étape hors du README** |

Corrections apportées au README avant cette répétition : bucket `pgbackups` créé par `make up` (il ne l'était par
aucune étape, S2 et S3 auraient échoué après une destruction totale), WAL-G, secrets, cache des images, extensions.

## Conditions et limites
- L'hôte était déjà préparé (`infra/setup-host.sh`, une seule fois, sudo) ; les secrets de `~/.config/projet/` et le
  cache des images sont restés sur l'hôte, comme ils le resteront pendant l'épreuve.
- La durée de `make up` dépend du réseau (Docker Hub) : 5 à 20 min observées.
- Épreuve filmée d'Ali TERRO à faire avant le 05/02/2027 ; résultats à reporter ici.
