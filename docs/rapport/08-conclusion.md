# 8. Conclusion

## Ce qui est démontré
- Une application à état (PostgreSQL alimenté en continu) est sauvegardée hors de son cluster, puis restaurée sur un
  second cluster après la destruction totale du premier, avec un contrôle de cohérence strict avant toute nouvelle
  écriture (J3, `make demo`).
- Trois stratégies mesurées selon un protocole écrit à l'avance (J4) : le RTO est du même ordre (15 à 19 s sur une base
  de 93 Mo) ; c'est le RPO qui les sépare, de la période de sauvegarde (S1, S2) à moins d'une minute (S3, WAL-G).
- Extensions : sauvegardes non supprimables pendant leur rétention (verrouillage COMPLIANCE), chiffrement sans coût
  mesurable, restauration d'un seul namespace (35 s, suppression du namespace comprise).
- Toute la plateforme se reconstruit de zéro par script, en 72 min avec la démonstration et les essais (J5, répétition).

## Recommandation
Pour cette application : **S3 (WAL-G) pour la base, avec S1 (Velero) pour les ressources Kubernetes**. S3 réduit la
perte de données d'un à deux ordres de grandeur sans allonger la reprise ; S1 reste nécessaire pour restaurer le reste
du namespace. Sauvegardes chiffrées et copie verrouillée, avec les clés copiées hors de l'hôte.

## Limites
- Un seul hôte physique : sa perte emporte les sauvegardes ; le sinistre est simulé au niveau des VM.
- Base petite (93 Mo) et 3 répétitions : les ordres de grandeur ne se transposent pas tels quels à une base de plusieurs Go.
- RTO de S3 mesuré avec une sauvegarde de base récente (minimum) ; démarrages lents isolés non expliqués (30 et 51 s
  d'attente avant la récupération, deux fois au premier essai après une reconstruction).
- MinIO Community Edition n'est plus maintenu en amont (ADR 0002).

## Suites possibles
VM `backup` sur une seconde machine ou copie vers un stockage distant ; sauvegarde de base S3 quotidienne et mesure du
RTO en fonction du volume de WAL à rejouer ; base plus volumineuse ; 5 répétitions.
