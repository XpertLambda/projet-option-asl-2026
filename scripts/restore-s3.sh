#!/usr/bin/env bash
# Reprise S3 sur cluster-b (docs/mesures/protocole.md) : PostgreSQL démarre depuis la dernière sauvegarde de base de
# WAL-G (initContainer), rejoue tous les WAL archivés puis est promu ; contrôle de cohérence, t1, RTO, RPO.
# t0 et la dernière écriture viennent de scripts/disaster.sh. Écrit "RESTORE ..." (même format que restore.sh).
# Usage : ./scripts/restore-s3.sh <préfixe_pg-s3>
set -euo pipefail
source "$(dirname "$0")/../infra/lib.sh"
# shellcheck source=scripts/lib-reprise.sh
source "$(dirname "$0")/lib-reprise.sh"

[[ $# -eq 1 ]] || die "usage : $0 <préfixe_pg-s3>"
PREFIX="$1"
STATE="$CACHE_DIR/last-disaster.env"
[[ -f "$STATE" ]] || die "aucun sinistre enregistré : lancer d'abord make disaster"
# shellcheck source=/dev/null
source "$STATE"
KB="$(kubeconfig cluster-b)"; [[ -f "$KB" ]] || die "kubeconfig absent : $KB"
K=(kubectl --kubeconfig "$KB")
REPO="$(dirname "$0")/.."

log "Reprise S3 : sauvegarde de base et WAL de $PREFIX sur cluster-b"
nettoyer_app_b
PG_REPLICAS=0 WRITER_REPLICAS=0 "$REPO/k8s/app/deploy.sh" cluster-b >/dev/null
"$REPO/k8s/app/pg-s3-secret.sh" cluster-b "$PREFIX"
"$REPO/k8s/app/reprise-wal.sh" cluster-b
pod_present() { "${K[@]}" -n app get pod postgres-0; }
wait_for "postgres-0 absent sur cluster-b" pod_present
"${K[@]}" -n app wait --for=condition=Ready pod/postgres-0 --timeout="$WAIT_TIMEOUT" >/dev/null \
  || { "${K[@]}" -n app logs postgres-0 -c reprise-wal 2>&1 | tail -10 | sed 's/^/   /'; die "postgres-0 non Ready sur cluster-b"; }
# PostgreSQL accepte des connexions en lecture pendant le rejeu : attendre la fin de la récupération
hors_recuperation() {
  # shellcheck disable=SC2016
  [[ "$("${K[@]}" -n app exec -i postgres-0 -c postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -X -At' \
    <<<"SELECT pg_is_in_recovery()" 2>/dev/null)" == f ]]
}
wait_for "PostgreSQL toujours en récupération sur cluster-b" hors_recuperation
"${K[@]}" -n app logs postgres-0 -c postgres 2>/dev/null | grep -E 'archive recovery|redo done|last completed transaction|promoted|ready to accept' | sed 's/^/   /' | tail -6
rc=0; finir_reprise "$PREFIX" || rc=$?
# Chronologie du démarrage (diagnostic, relevé après t1 : hors du RTO). Deux premiers essais S3 après une
# reconstruction ont attendu 30 et 51 s avant le début de la récupération, contre 9 à 10 s d'habitude.
info "chronologie de postgres-0 : $("${K[@]}" -n app get pod postgres-0 -o jsonpath='création {.metadata.creationTimestamp}, planifié {.status.conditions[?(@.type=="PodScheduled")].lastTransitionTime}, reprise-wal {.status.initContainerStatuses[0].state.terminated.startedAt} à {.status.initContainerStatuses[0].state.terminated.finishedAt}, postgres démarré {.status.containerStatuses[?(@.name=="postgres")].state.running.startedAt}' 2>/dev/null)"
"${K[@]}" -n app get events --sort-by=.lastTimestamp -o custom-columns=HEURE:.lastTimestamp,OBJET:.involvedObject.name,RAISON:.reason --no-headers 2>/dev/null | sed 's/^/      /' | tail -15
exit "$rc"
