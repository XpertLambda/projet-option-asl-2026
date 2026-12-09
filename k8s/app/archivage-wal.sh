#!/usr/bin/env bash
# Stratégie S3, côté cluster-a : active l'archivage continu des WAL de PostgreSQL vers MinIO avec WAL-G
# (ADR 0006) : archive_mode, archive_command et archive_timeout = 60 s, identifiants du Secret pg-s3, binaire
# monté depuis /opt/projet/bin. PostgreSQL redémarre ; le Secret pg-s3 doit exister (pg-s3-secret.sh). Idempotent.
# Usage : ./k8s/app/archivage-wal.sh <cluster-a>
set -euo pipefail
source "$(dirname "$0")/../../infra/lib.sh"

[[ $# -eq 1 ]] || die "usage : $0 <cluster-a>"
KC="$(kubeconfig "$1")"; K=(kubectl --kubeconfig "$KC" -n app)
"${K[@]}" get secret pg-s3 >/dev/null 2>&1 || die "secret pg-s3 absent : ./k8s/app/pg-s3-secret.sh $1 <préfixe>"
if [[ "$("${K[@]}" get statefulset postgres -o jsonpath='{.spec.template.spec.containers[0].args}')" == *archive_mode* ]]; then
  info "archivage déjà activé"; exit 0
fi
log "Archivage des WAL sur $1 (archive_timeout = 60 s)"
"${K[@]}" patch statefulset postgres --type=json -p '[
  {"op":"add","path":"/spec/template/spec/containers/0/args","value":["postgres","-c","archive_mode=on","-c","archive_command=/opt/projet/bin/wal-g wal-push %p","-c","archive_timeout=60"]},
  {"op":"add","path":"/spec/template/spec/containers/0/envFrom","value":[{"secretRef":{"name":"pg-s3"}}]},
  {"op":"add","path":"/spec/template/spec/containers/0/volumeMounts/-","value":{"name":"bin","mountPath":"/opt/projet/bin","readOnly":true}},
  {"op":"add","path":"/spec/template/spec/volumes","value":[{"name":"bin","hostPath":{"path":"/opt/projet/bin","type":"Directory"}}]}
]' >/dev/null
"${K[@]}" rollout status statefulset/postgres --timeout="$WAIT_TIMEOUT" >/dev/null
"${K[@]}" wait --for=condition=Ready pod/postgres-0 --timeout="$WAIT_TIMEOUT" >/dev/null
mode="$("${K[@]}" exec postgres-0 -c postgres -- sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -X -At -c "SHOW archive_mode" -c "SHOW archive_timeout"')"
info "PostgreSQL redémarré : archive_mode / archive_timeout = $(tr '\n' ' ' <<<"$mode")"
