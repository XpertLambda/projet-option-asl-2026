#!/usr/bin/env bash
# Crée dans le namespace app le Secret pg-s3 : accès de WAL-G au bucket pgbackups de MinIO, sous le préfixe
# donné (un préfixe par essai : les noms de segments de WAL de deux instances de cluster-a se chevauchent).
# Les identifiants viennent de ~/.config/projet/ (hors Git). Idempotent.
# CHIFFREMENT=oui : ajoute la clé libsodium de WAL-G (sauvegardes et dumps chiffrés, séries S2-C et S3-C), générée
# une fois dans ~/.config/projet/walg-chiffrement.env. Sans cette clé, les sauvegardes chiffrées sont illisibles.
# Usage : [CHIFFREMENT=oui] ./k8s/app/pg-s3-secret.sh <cluster-a|cluster-b> <préfixe>
set -euo pipefail
source "$(dirname "$0")/../../infra/lib.sh"

[[ $# -eq 2 ]] || die "usage : $0 <cluster-a|cluster-b> <préfixe>"
KC="$(kubeconfig "$1")"; [[ -f "$KC" ]] || die "kubeconfig absent : $KC"
[[ -f "$CONF_DIR/pgbackups-minio.env" ]] || die "bucket pgbackups absent : ./infra/install-minio-pg.sh"
# shellcheck disable=SC1091
source "$CONF_DIR/pgbackups-minio.env"
CLE=()
if [[ "${CHIFFREMENT:-non}" == oui ]]; then
  ensure_dir_private "$CONF_DIR"
  if [[ ! -f "$CONF_DIR/walg-chiffrement.env" ]]; then
    ( umask 077; printf 'WALG_LIBSODIUM_KEY=%s\n' "$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')" > "$CONF_DIR/walg-chiffrement.env" )
    info "clé de chiffrement de WAL-G générée dans $CONF_DIR/walg-chiffrement.env (à copier hors de l'hôte)"
  fi
  # shellcheck disable=SC1091
  source "$CONF_DIR/walg-chiffrement.env"
  CLE=(--from-literal=WALG_LIBSODIUM_KEY="$WALG_LIBSODIUM_KEY" --from-literal=WALG_LIBSODIUM_KEY_TRANSFORM=hex)
fi
kubectl --kubeconfig "$KC" -n app create secret generic pg-s3 \
  --from-literal=WALG_S3_PREFIX="s3://pgbackups/$2" \
  --from-literal=AWS_ENDPOINT="http://$(vm_ip backup):9000" --from-literal=AWS_S3_FORCE_PATH_STYLE=true \
  --from-literal=AWS_REGION=us-east-1 \
  --from-literal=AWS_ACCESS_KEY_ID="$PG_ACCESS_KEY" --from-literal=AWS_SECRET_ACCESS_KEY="$PG_SECRET_KEY" \
  "${CLE[@]}" --dry-run=client -o yaml | kubectl --kubeconfig "$KC" apply -f - >/dev/null
info "secret pg-s3 sur $1 (préfixe s3://pgbackups/$2, chiffrement : ${CHIFFREMENT:-non})"
