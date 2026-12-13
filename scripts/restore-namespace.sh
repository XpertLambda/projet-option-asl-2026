#!/usr/bin/env bash
# Restauration d'un seul namespace (extension du J4, série S1-NS, docs/mesures/protocole.md, avenant du 13/12) :
# après un sinistre logique (namespace app supprimé sur cluster-a par scripts/disaster.sh --namespace), restaure
# seulement le namespace app depuis une sauvegarde Velero, sur cluster-a même, l'écrivain restant à 0 réplique ;
# puis contrôle de cohérence, t1, RTO, RPO et première écriture (scripts/lib-reprise.sh, même logique que restore.sh).
# t0 et la dernière écriture viennent de ~/.cache/projet/last-disaster.env. Écrit "RESTORE ..." (format de restore.sh).
# Usage : ./scripts/restore-namespace.sh [nom_de_sauvegarde]   (dernière sauvegarde planifiée terminée par défaut)
set -euo pipefail
source "$(dirname "$0")/../infra/lib.sh"
# shellcheck source=scripts/lib-reprise.sh
source "$(dirname "$0")/lib-reprise.sh"

STATE="$CACHE_DIR/last-disaster.env"
[[ -f "$STATE" ]] || die "aucun sinistre enregistré : lancer d'abord CONFIRM_DISASTER=yes ./scripts/disaster.sh --namespace"
# shellcheck source=/dev/null
source "$STATE"
KA="$(kubeconfig cluster-a)"; [[ -f "$KA" ]] || die "kubeconfig absent : $KA"
K=(kubectl --kubeconfig "$KA"); V=(velero --kubeconfig "$KA")
CIBLE=cluster-a
REPO="$(dirname "$0")/.."

BACKUP="${1:-}"
if [[ -z "$BACKUP" ]]; then
  BACKUP="$("${K[@]}" -n velero get backup -l velero.io/schedule-name=app-15min --sort-by=.metadata.creationTimestamp \
    -o jsonpath='{range .items[?(@.status.phase=="Completed")]}{.metadata.name}{"\n"}{end}' | tail -1)"
fi
[[ -n "$BACKUP" ]] || die "aucune sauvegarde planifiée terminée sur cluster-a"
log "Restauration du seul namespace app depuis $BACKUP sur cluster-a"

# Le namespace doit avoir disparu (volume compris) avant la restauration
if "${K[@]}" get namespace app >/dev/null 2>&1; then
  info "namespace app encore présent sur cluster-a : attente de sa suppression"
  "${K[@]}" delete namespace app --wait=true --timeout="$WAIT_TIMEOUT" >/dev/null
fi
"${K[@]}" apply -f "$REPO/k8s/velero/restore-modifier.yaml" >/dev/null
RESTORE="ns-${BACKUP:0:40}-$(date +%H%M%S)"
"${V[@]}" restore create "$RESTORE" --from-backup "$BACKUP" --include-namespaces app \
  --resource-modifier-configmap restore-writer-zero --wait | tail -1 | sed 's/^/   /'
phase="$("${K[@]}" -n velero get restore "$RESTORE" -o jsonpath='{.status.phase}')"
[[ "$phase" == Completed ]] || die "restauration $RESTORE en phase $phase (velero restore logs $RESTORE)"
info "namespaces restaurés : $("${K[@]}" -n velero get restore "$RESTORE" -o jsonpath='{.spec.includedNamespaces}')"

pg_pod_present() { "${K[@]}" -n app get pod postgres-0; }
wait_for "postgres-0 absent sur cluster-a après la restauration" pg_pod_present
"${K[@]}" -n app wait --for=condition=Ready pod/postgres-0 --timeout="$WAIT_TIMEOUT" >/dev/null \
  || die "postgres-0 non Ready sur cluster-a"
replicas="$("${K[@]}" -n app get deployment writer -o jsonpath='{.spec.replicas}')"
[[ "$replicas" == 0 ]] || { "${K[@]}" -n app scale deployment/writer --replicas=0 >/dev/null; die "l'écrivain n'était pas à 0 réplique ($replicas)"; }
finir_reprise "$BACKUP"
