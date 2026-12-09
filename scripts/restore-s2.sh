#!/usr/bin/env bash
# Reprise S2 sur cluster-b (docs/mesures/protocole.md) : application déployée avec une base vide et l'écrivain à
# 0 réplique, dump téléchargé depuis MinIO puis restauré avec pg_restore, contrôle de cohérence, t1, RTO, RPO.
# t0 et la dernière écriture viennent de scripts/disaster.sh. Écrit "RESTORE ..." (même format que restore.sh).
# Usage : ./scripts/restore-s2.sh <nom_du_dump> <préfixe_pg-s3>
set -euo pipefail
source "$(dirname "$0")/../infra/lib.sh"
# shellcheck source=scripts/lib-reprise.sh
source "$(dirname "$0")/lib-reprise.sh"

[[ $# -eq 2 ]] || die "usage : $0 <nom_du_dump> <préfixe_pg-s3>"
DUMP="$1"; PREFIX="$2"
STATE="$CACHE_DIR/last-disaster.env"
[[ -f "$STATE" ]] || die "aucun sinistre enregistré : lancer d'abord make disaster"
# shellcheck source=/dev/null
source "$STATE"
KB="$(kubeconfig cluster-b)"; [[ -f "$KB" ]] || die "kubeconfig absent : $KB"
K=(kubectl --kubeconfig "$KB")
REPO="$(dirname "$0")/.."

log "Reprise S2 : dump $DUMP sur cluster-b"
nettoyer_app_b
PG_REPLICAS=1 WRITER_REPLICAS=0 "$REPO/k8s/app/deploy.sh" cluster-b >/dev/null
"$REPO/k8s/app/pg-s3-secret.sh" cluster-b "$PREFIX"
sed "s|@POSTGRES_VERSION@|$(ver postgres_version)|; s|@DUMP@|$DUMP|" "$REPO/k8s/app/pgrestore-job.yaml" | "${K[@]}" apply -f - >/dev/null
"${K[@]}" -n app wait --for=condition=complete job/pgrestore --timeout="$WAIT_TIMEOUT" >/dev/null \
  || { "${K[@]}" -n app logs job/pgrestore 2>&1 | tail -15 | sed 's/^/   /'; die "pg_restore en échec sur cluster-b"; }
"${K[@]}" -n app logs job/pgrestore | grep '^RESTAURATION' | sed 's/^/   /'
finir_reprise "$DUMP"
