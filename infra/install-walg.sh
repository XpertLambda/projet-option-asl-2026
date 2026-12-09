#!/usr/bin/env bash
# Installe WAL-G (version figée dans versions.yaml) sur une VM, dans /opt/projet/bin/wal-g. Les pods qui en ont
# besoin le montent en lecture seule : S2 envoie ses dumps avec "wal-g st", S3 archive les WAL (ADR 0006).
# L'archive est téléchargée une fois, son empreinte est vérifiée, elle est gardée dans ~/.cache/projet/ (hors Git).
# Aucun fichier temporaire n'est créé sur la VM. Idempotent.
# Usage : ./infra/install-walg.sh <cluster-a|cluster-b>
set -euo pipefail
source "$(dirname "$0")/lib.sh"

[[ $# -eq 1 ]] || die "usage : $0 <cluster-a|cluster-b>"
VM="$1"; VER="$(ver walg_version)"; SHA="$(ver walg_sha256)"
BIN="$CACHE_DIR/wal-g.$VER"
ensure_dir_private "$CACHE_DIR"

if [[ ! -f "$BIN" ]]; then
  log "WAL-G $VER : téléchargement et vérification"
  dir="$CACHE_DIR/walg-$VER"; mkdir -p "$dir"
  curl -fsSL --retry 3 -o "$dir/wal-g.tar.gz" \
    "https://github.com/wal-g/wal-g/releases/download/$VER/wal-g-pg-22.04-amd64.tar.gz"
  [[ "$(sha256sum "$dir/wal-g.tar.gz" | cut -d' ' -f1)" == "$SHA" ]] || die "empreinte de l'archive WAL-G différente de versions.yaml"
  tar -xzf "$dir/wal-g.tar.gz" -C "$dir"
  mv "$dir/wal-g-pg-22.04-amd64" "$BIN"
fi
HOSTSUM="$(sha256sum "$BIN" | cut -d' ' -f1)"
if [[ "$(vm_ssh "$VM" 'sha256sum /opt/projet/bin/wal-g 2>/dev/null | cut -d" " -f1' || true)" == "$HOSTSUM" ]]; then
  info "WAL-G déjà présent sur $VM"
else
  vm_ssh "$VM" 'sudo mkdir -p /opt/projet/bin && sudo tee /opt/projet/bin/wal-g >/dev/null && sudo chmod 0755 /opt/projet/bin/wal-g' < "$BIN"
  info "WAL-G $VER installé sur $VM"
fi
