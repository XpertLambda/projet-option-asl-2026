#!/usr/bin/env bash
# Stratégie S3, côté cluster-b : PostgreSQL démarre depuis la dernière sauvegarde de base de WAL-G puis rejoue
# tous les WAL archivés (restauration à l'instant le plus récent). Un initContainer récupère la sauvegarde de base
# dans le volume vide (wal-g backup-fetch), écrit recovery.signal et restore_command ; PostgreSQL promeut la base
# à la fin des WAL. À lancer après deploy.sh avec PG_REPLICAS=0 et pg-s3-secret.sh ; démarre PostgreSQL.
# Usage : ./k8s/app/reprise-wal.sh <cluster-b>
set -euo pipefail
source "$(dirname "$0")/../../infra/lib.sh"

[[ $# -eq 1 ]] || die "usage : $0 <cluster-b>"
KC="$(kubeconfig "$1")"; K=(kubectl --kubeconfig "$KC" -n app)
"${K[@]}" get secret pg-s3 >/dev/null 2>&1 || die "secret pg-s3 absent : ./k8s/app/pg-s3-secret.sh $1 <préfixe>"
PG="$(ver postgres_version)"
init_script='set -e
if [ ! -s "$PGDATA/PG_VERSION" ]; then
  mkdir -p "$PGDATA"
  /opt/projet/bin/wal-g backup-fetch "$PGDATA" LATEST
  touch "$PGDATA/recovery.signal"
  echo "restore_command = '"'"'/opt/projet/bin/wal-g wal-fetch %f %p'"'"'" >> "$PGDATA/postgresql.auto.conf"
  chown -R 999:999 /var/lib/postgresql/data
  chmod 700 "$PGDATA"
fi'
patch="$(python3 -I - "$PG" "$init_script" <<'PY'
import json, sys
pg, script = sys.argv[1], sys.argv[2]
mount = {"name": "bin", "mountPath": "/opt/projet/bin", "readOnly": True}
init = {"name": "reprise-wal", "image": "postgres:" + pg, "command": ["sh", "-c", script],
        "env": [{"name": "PGDATA", "value": "/var/lib/postgresql/data/pgdata"}],
        "envFrom": [{"secretRef": {"name": "pg-s3"}}],
        "volumeMounts": [mount, {"name": "data", "mountPath": "/var/lib/postgresql/data"}]}
print(json.dumps([
  {"op": "add", "path": "/spec/template/spec/initContainers", "value": [init]},
  {"op": "add", "path": "/spec/template/spec/containers/0/envFrom", "value": [{"secretRef": {"name": "pg-s3"}}]},
  {"op": "add", "path": "/spec/template/spec/containers/0/volumeMounts/-", "value": mount},
  {"op": "add", "path": "/spec/template/spec/volumes", "value": [{"name": "bin", "hostPath": {"path": "/opt/projet/bin", "type": "Directory"}}]},
]))
PY
)"
log "Reprise de PostgreSQL depuis WAL-G sur $1"
"${K[@]}" patch statefulset postgres --type=json -p "$patch" >/dev/null
"${K[@]}" scale statefulset/postgres --replicas=1 >/dev/null
