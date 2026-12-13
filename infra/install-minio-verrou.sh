#!/usr/bin/env bash
# Extension du J4 (ADR 0007) : bucket MinIO "velero-verrou" avec verrouillage des objets (object lock, versionnage
# implicite) et rétention par défaut en mode COMPLIANCE : aucune version d'objet ne peut être supprimée avant la fin de
# la rétention, ni par l'utilisateur Velero ni par l'administrateur. L'utilisateur Velero reçoit l'accès à ce bucket en
# plus du bucket velero. Le bucket velero principal n'est pas modifié. Idempotent.
# Usage : ./infra/install-minio-verrou.sh      (RETENTION_VERROU=3d par défaut, égale au TTL des sauvegardes)
set -euo pipefail
source "$(dirname "$0")/lib.sh"

RETENTION="${RETENTION_VERROU:-3d}"
[[ -f "$CONF_DIR/minio.env" && -f "$CONF_DIR/velero-minio.env" ]] || die "MinIO absent : make minio d'abord"
# shellcheck disable=SC1091
source "$CONF_DIR/minio.env"; source "$CONF_DIR/velero-minio.env"
POLICY='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["s3:*"],"Resource":["arn:aws:s3:::velero-verrou","arn:aws:s3:::velero-verrou/*"]}]}'

log "Bucket velero-verrou (verrouillage des objets, rétention COMPLIANCE $RETENTION)"
{
  printf 'export ROOT_USER=%q ROOT_PASS=%q VELERO_USER=%q POLICY=%q RETENTION=%q\n' \
    "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" "$VELERO_ACCESS_KEY" "$POLICY" "$RETENTION"
  cat <<'REMOTE'
set -euo pipefail
export MC_HOST_local="http://$ROOT_USER:$ROOT_PASS@127.0.0.1:9000"
# Le verrouillage ne s'active qu'à la création du bucket
if ! mc --quiet ls local/velero-verrou >/dev/null 2>&1; then mc --quiet mb --with-lock local/velero-verrou; fi
mc --quiet retention set --default COMPLIANCE "$RETENTION" local/velero-verrou >/dev/null
printf '%s' "$POLICY" > /tmp/velero-verrou-policy.json
mc --quiet admin policy create local velero-verrou-bucket /tmp/velero-verrou-policy.json
mc --quiet admin policy attach local velero-verrou-bucket --user "$VELERO_USER" 2>&1 | grep -v 'already' || true
echo "   verrouillage : $(mc --quiet retention info --default local/velero-verrou | tr -s ' ' | tr '\n' ' ')"
echo "   versionnage : $(mc --quiet version info local/velero-verrou)"
REMOTE
} | vm_ssh backup 'sudo bash -s'
