#!/usr/bin/env bash
# Bucket "pgbackups" de MinIO pour S2 (dumps) et S3 (WAL-G), avec un utilisateur dédié limité à ce bucket
# (même principe que pour Velero, ADR 0002). Identifiants générés dans ~/.config/projet/ (hors Git). Idempotent.
# Usage : ./infra/install-minio-pg.sh
set -euo pipefail
source "$(dirname "$0")/lib.sh"

ensure_dir_private "$CONF_DIR"
[[ -f "$CONF_DIR/minio.env" ]] || die "MinIO absent : make minio d'abord"
if [[ ! -f "$CONF_DIR/pgbackups-minio.env" ]]; then
  ( umask 077; printf 'PG_ACCESS_KEY=pgbackups\nPG_SECRET_KEY=%s\n' "$(rand 32)" > "$CONF_DIR/pgbackups-minio.env" )
  info "identifiants générés dans $CONF_DIR/pgbackups-minio.env"
fi
# shellcheck disable=SC1091
source "$CONF_DIR/minio.env"; source "$CONF_DIR/pgbackups-minio.env"
POLICY='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["s3:*"],"Resource":["arn:aws:s3:::pgbackups","arn:aws:s3:::pgbackups/*"]}]}'

log "Bucket pgbackups et utilisateur dédié"
{
  printf 'export ROOT_USER=%q ROOT_PASS=%q PG_USER=%q PG_PASS=%q POLICY=%q\n' \
    "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" "$PG_ACCESS_KEY" "$PG_SECRET_KEY" "$POLICY"
  cat <<'REMOTE'
set -euo pipefail
export MC_HOST_local="http://$ROOT_USER:$ROOT_PASS@127.0.0.1:9000"
mc --quiet mb --ignore-existing local/pgbackups
printf '%s' "$POLICY" > /tmp/pgbackups-policy.json
mc --quiet admin policy create local pgbackups-bucket /tmp/pgbackups-policy.json
mc --quiet admin user add local "$PG_USER" "$PG_PASS"
mc --quiet admin policy attach local pgbackups-bucket --user "$PG_USER" 2>&1 | grep -v 'already' || true
echo "bucket pgbackups prêt"
REMOTE
} | vm_ssh backup 'sudo bash -s'

log "Contrôle avec l'utilisateur pgbackups (son bucket accessible, celui de Velero refusé)"
{
  printf 'export MC_HOST_p=%q\n' "http://$PG_ACCESS_KEY:$PG_SECRET_KEY@127.0.0.1:9000"
  cat <<'CHECK'
mc --quiet ls p/pgbackups >/dev/null && echo '   utilisateur pgbackups : accès à pgbackups OK'
if mc --quiet ls p/velero >/dev/null 2>&1; then echo '   ERREUR : pgbackups lit le bucket velero'; exit 1
else echo '   utilisateur pgbackups : bucket velero refusé (OK)'; fi
CHECK
} | vm_ssh backup 'bash -s'
